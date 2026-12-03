# Explicit proposed requirements, separate from the current-behavior baseline.
# Run directly through script/run_local_tests.sh; failing assertions are not skipped.
require "test_helper"

class PdaHealthReadinessContract < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def list(language,urls=[])
    klass=RdfsClass.find_or_create_by!(name:"ResourceList")
    page=@site.webpages.create!(url:"https://example.org/#{language}/list",language:language,rdf_uri:"urn:list:#{language}",rdfs_class:klass)
    property=Property.find_or_create_by!(rdfs_class:klass,label:"Webpage URL List") { |p| p.uri="urn:urls" }
    source=@site.sources.create!(property:property,selected:true,language:language,algorithm_value:"xpath=//a/@href")
    page.statements.create!(source:source,selected_individual:true,status:"ok",cache:JSON.generate(urls))
    declaration=Property.find_or_create_by!(rdfs_class:klass,label:"RDF Class") { |p| p.uri="urn:class" }
    fixed=@site.sources.create!(property:declaration,selected:true,language:language,algorithm_value:"manual=Event")
    page.statements.create!(source:fixed,selected_individual:true,status:"ok",cache:"Event")
  end

  %w[single all].each do |mode|
    test "C1 #{mode} pairing requires an English list without a refresh" do
      list("fr")
      @site.update_columns(auto_pair_events:true,resource_list_refresh_plan:{"__language_mode"=>mode})
      issues=Health::Assessment.call(website:@site)[:operational_issues]
      assert issues.any? { |issue| issue[:code]=="missing_resource_list_language" && issue[:summary].include?("EN") }
    end
  end

  test "C2 missing English Title is reported while neutral Dates and Location remain valid" do
    list("fr");list("en")
    @sources.fetch(@title_property).update_columns(language:"fr")
    @site.update_columns(auto_pair_events:true)
    issues=Health::Assessment.call(website:@site)[:operational_issues]
    assert issues.any? { |issue| issue[:code]=="missing_required_source_language" && issue[:summary].match?(/EN.*Title|Title.*EN/) }
  end

  test "C3 saved inventory comparison is measurable without independent verification" do
    page=health_event(1);missing="https://example.org/fr/missing"
    list("fr",[page.url,missing])
    assert_equal [missing],Health::Assessment.call(website:@site).dig(:saved_inventory,:missing_urls)
  end

  test "C4 invalid saved Dates should not satisfy the publication requirement" do
    page=health_event(1)
    page.statements.find_by!(source:@sources.fetch(@date_property)).update_columns(cache:"not-an-iso-date",status:"ok")
    health_inventory([page.url])
    assert_equal 0,Health::Assessment.call(website:@site).dig(:dimensions,"correctness",:metrics,:publishable_requirements_met),
      "Existing publication policy checks nonempty saved Dates rather than parsing their validity; policy correction remains separately reviewed"
  end
end
