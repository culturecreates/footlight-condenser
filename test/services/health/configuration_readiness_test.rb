require "test_helper"

class Health::ConfigurationReadinessTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def source(label,language,klass:"Event",owner:@site,dsl:"xpath=//h1")
    kind=RdfsClass.find_or_create_by!(name:klass)
    property=Property.find_or_create_by!(rdfs_class:kind,label:label) { |p| p.uri="urn:readiness:#{klass}:#{label.parameterize}" }
    owner.sources.create!(property:property,language:language,selected:true,algorithm_value:dsl)
  end

  def list(language,owner:@site,target:nil,kind:"Event")
    klass=RdfsClass.find_or_create_by!(name:"ResourceList")
    page=owner.webpages.create!(url:"https://example.org/#{language}/#{owner.id}/list",language:language,rdf_uri:"urn:readiness:list:#{owner.id}:#{language}",rdfs_class:klass,discovery_target_website:target)
    {"RDF Class"=>"manual=#{kind}","Webpage URL List"=>"xpath=//a/@href","URI List"=>'%%RL-URL%%;uri="footlight"'}.each do |label,dsl|
      template=source(label,language,klass:"ResourceList",owner:owner,dsl:dsl)
      page.statements.create!(source:template,selected_individual:true,status:"ok",cache:label=="RDF Class" ? kind : "[]")
    end
    page
  end

  def ready = Health::ConfigurationReadiness.call(website:@site)

  test "French-only configuration with pairing off does not require English" do
    list("fr")
    assert ready[:ready]
    assert_equal ["fr"],ready[:required_languages]
    assert_empty ready[:missing_resource_list_languages]
  end

  %w[single all].each do |mode|
    test "automatic pairing independently requires EN ResourceList in #{mode} mode" do
      list("fr")
      @site.update_columns(auto_pair_events:true,resource_list_refresh_plan:{"__language_mode"=>mode})
      assert_equal ["en"],ready[:missing_resource_list_languages]
      assert_not ready[:ready]
      issue=Health::Assessment.call(website:@site)[:operational_issues].find { |i| i[:code]=="missing_resource_list_language" }
      assert_match(/EN/,issue[:summary])
    end
  end

  test "neutral requirements and both lists are configured but never verified by configuration alone" do
    list("fr");list("en")
    @site.update_columns(auto_pair_events:true)
    report=ready
    assert report[:configured]
    assert report[:ready]
    assert_equal "configured_unverified",report[:state]
    assert_equal false,report[:verified]
    assert_equal false,report[:import_authorized]
    assert_empty report[:source_issues]
  end

  test "single-language restriction is separately visible even when both language prerequisites exist" do
    list("fr");list("en")
    @site.update_columns(auto_pair_events:true,resource_list_refresh_plan:{"__language_mode"=>"single"})
    assert ready[:configured]
    assert_not ready[:ready]
    assert ready[:language_mode_restricts_pairing]
  end

  test "missing English Title Source is identified without demanding duplicate neutral Dates or Location" do
    list("fr");list("en")
    @sources.fetch(@title_property).update_columns(language:"fr")
    @site.update_columns(auto_pair_events:true)
    assert_equal [["Title","en","missing"]],ready[:source_issues].map { |i| i.values_at(:label,:language,:state) }
    issue=Health::Assessment.call(website:@site)[:operational_issues].find { |i| i[:code]=="missing_required_source_language" }
    assert_includes issue[:path],"seedurl=health-source"
    assert_includes issue[:path],"language=en"
    assert Rails.application.routes.recognize_path(URI(issue[:path]).path,method: :get)
  end

  test "ambiguous selected templates stay ambiguous and do not choose a winner" do
    list("fr");list("en");source("Dates","")
    @site.update_columns(auto_pair_events:true)
    before=@site.sources.order(:id).pluck(:id,:selected,:algorithm_value)
    issues=ready[:source_issues].select { |i| i[:label]=="Dates" }
    assert_not_empty issues
    assert issues.all? { |i| i[:state]=="ambiguous" && i[:source_ids].size==2 }
    assert_not ready[:ready]
    assert_equal before,@site.sources.order(:id).pluck(:id,:selected,:algorithm_value)
  end

  test "exact language templates take precedence over neutral fallback without changing selections" do
    list("fr");list("en");source("Title","en")
    @site.update_columns(auto_pair_events:true)
    assert ready[:ready]
    assert @sources.fetch(@title_property).reload.selected?
  end

  test "a usable virtual location satisfies the alternative requirement" do
    list("fr");list("en")
    @sources.fetch(@location_property).update_columns(selected:false)
    source("VirtualLocation","")
    @site.update_columns(auto_pair_events:true)
    assert ready[:ready]
  end

  test "empty or invalid library DSL is configuration evidence rather than an extraction failure" do
    list("fr");list("en")
    @sources.fetch(@date_property).update_columns(algorithm_value:"")
    @site.update_columns(auto_pair_events:true)
    assert ready[:source_issues].any? { |i| i[:label]=="Dates" && i[:state]=="invalid_dsl" }
    @sources.fetch(@date_property).update_columns(algorithm_value:'$$UNKNOWN_HEALTH_TEST_LIBRARY$$')
    assert ready[:source_issues].any? { |i| i[:label]=="Dates" && i[:state]=="invalid_dsl" }
    assert_empty @site.resource_list_refresh_runs
  end

  test "a missing required Source is visible for an ordinary French-only site" do
    list("fr")
    @sources.fetch(@date_property).update_columns(selected:false)
    assert ready[:source_issues].any? { |item| item[:label]=="Dates" && item[:language]=="fr" }
    assert_not ready[:ready]
  end

  test "externally owned list templates are checked in their owner context" do
    owner=Website.create!(name:"External list owner",seedurl:"external-owner")
    list("fr",owner:owner,target:@site)
    en=list("en",owner:owner,target:@site)
    owner.sources.joins(:property).where(properties:{label:"URI List"},language:"en").update_all(selected:false)
    @site.update_columns(auto_pair_events:true)
    issue=ready[:source_issues].find { |i| i[:webpage_id]==en.id && i[:label]=="URI List" }
    assert_equal owner.id,issue[:owner_website_id]
    assert_equal "external-owner",issue[:owner_seedurl]
  end

  test "a non-Event list does not satisfy Event discovery prerequisites" do
    RdfsClass.find_or_create_by!(name:"Place")
    list("fr",kind:"Place")
    assert_equal ["fr"],ready[:missing_resource_list_languages]
  end

  test "an invalid fixed discovery class is visible before fetching" do
    list("fr");list("en")
    @site.sources.joins(:property).where(language:"en",properties:{label:"RDF Class"}).update_all(algorithm_value:"manual=UnknownClass")
    @site.update_columns(auto_pair_events:true)
    assert ready[:source_issues].any? { |i| i[:label]=="RDF Class" && i[:language]=="en" && i[:state]=="invalid_dsl" }
    assert_not ready[:ready]
  end

  test "readiness and Event Health never fetch or create operational evidence" do
    list("fr");list("en")
    @site.update_columns(auto_pair_events:true)
    page=health_event(1)
    Distillator::FetchService.expects(:fetch_result).never
    CoordinatedResourceListRefreshJob.expects(:perform_later).never
    assert_no_difference ["Webpage.count","Statement.count","ResourceListRefreshRun.count"] do
      assert ready[:ready]
      assert_nil Health::Assessment.call(website:@site,webpage:page)[:configuration_readiness]
    end
  end
end
