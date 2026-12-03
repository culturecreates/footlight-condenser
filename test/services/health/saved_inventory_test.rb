require "test_helper"

class Health::SavedInventoryTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def list(language:"fr",urls:[],owner:@site,target:nil)
    klass=RdfsClass.find_or_create_by!(name:"ResourceList")
    page=owner.webpages.create!(url:"https://example.org/#{language}/lists/#{owner.webpages.count}",language:language,
      rdf_uri:"urn:saved:#{owner.id}:#{owner.webpages.count}",rdfs_class:klass,discovery_target_website:target)
    {"RDF Class"=>["manual=Event","Event"],"Webpage URL List"=>["xpath=//a/@href",JSON.generate(urls)]}.each do |label,(dsl,cache)|
      property=Property.find_or_create_by!(rdfs_class:klass,label:label) { |p| p.uri="urn:saved:#{label.parameterize}" }
      source=owner.sources.find_or_create_by!(property:property,language:language) { |s| s.selected=true;s.algorithm_value=dsl }
      page.statements.create!(source:source,selected_individual:true,status:"ok",cache:cache)
    end
    page
  end

  def saved = Health::Assessment.call(website:@site).fetch(:saved_inventory)

  test "saved set comparison works without an independent discovery receipt" do
    page=health_event(1);missing="https://example.org/fr/missing"
    list(urls:[page.url,missing])
    result=saved
    assert_equal [2,1],result.values_at(:expected_count,:acquired_expected_count)
    assert_equal [missing],result[:missing_urls]
    assert_equal false,result[:independently_verified_current_inventory]
    assert_equal false,Health::Assessment.call(website:@site).dig(:confidence,:independent_inventory)
  end

  test "duplicate sightings count once and additional acquired URLs stay separate" do
    first,other=health_event(1),health_event(2)
    2.times { list(urls:[first.url,first.url]) }
    assert_equal 1,saved[:expected_count]
    assert_equal [other.url],saved[:additional_urls]
  end

  test "old usable retained lists are measurable after a failed attempt" do
    page=health_event(1);list_page=list(urls:[page.url])
    row=list_page.statements.joins(source: :property).find_by!(properties:{label:"Webpage URL List"})
    row.update_columns(status:"problem",cache_refreshed:30.days.ago,fetch_provenance:{attempt:{result:"failed"}})
    assert_equal "available",saved[:state]
    assert_equal 1,saved[:expected_count]
    assert_equal "problem",saved[:lists].first[:latest_statement_status]
    assert_equal 30.days.ago,row.reload.cache_refreshed
  end

  test "missing and empty arrays are different evidence" do
    assert_equal "unavailable",saved[:state]
    assert_nil saved[:missing_urls]
    list(urls:[])
    assert_equal "available",saved[:state]
    assert_equal 0,saved[:expected_count]
    assert_equal [],saved[:missing_urls]
  end

  test "an invalid list leaves a measurable subset but never a complete denominator" do
    page=health_event(1);list(urls:[page.url]);bad=list(urls:[])
    bad.statements.joins(source: :property).find_by!(properties:{label:"Webpage URL List"}).update_columns(cache:'["javascript:alert(1)"]')
    result=saved
    assert_equal "partial",result[:state]
    assert_equal 1,result[:expected_count]
    assert_equal false,result[:complete_saved_inventory]
    assert_nil result[:additional_urls]
  end

  test "language restrictions preserve counterpart pages without flagging them as unexpected URLs" do
    fr=health_event(1);en=health_event(2,language:"en",rdf_uri:fr.rdf_uri)
    list(urls:[fr.url]);list(language:"en",urls:[en.url])
    @site.update_columns(resource_list_refresh_plan:{"__language_mode"=>"single"})
    assert_equal 1,saved[:expected_count]
    assert_equal 1,saved[:logical_event_resources]
    assert_equal [en.url],saved[:retained_inactive_language_urls]
    assert_empty saved[:additional_urls]
    @site.update_columns(resource_list_refresh_plan:{"__language_mode"=>"all"})
    assert_equal 2,saved[:expected_count]
    assert_equal 2,@site.webpages.event_pages.count
  end

  test "compact and full RDF identifiers represent one logical Event" do
    fr=health_event(1)
    health_event(2,language:"en",rdf_uri:fr.rdf_uri.sub("footlight:","http://kg.footlight.io/resource/"))
    assert_equal 1,saved[:logical_event_resources]
  end

  test "current historical evidence is shared with coverage and future Dates override it" do
    old=health_event(1,dates:false);current=health_event(2)
    list(urls:[old.url,current.url])
    confirm_health_history(old);confirm_health_history(current)
    result=saved
    assert_equal 1,result[:expected_count]
    assert_equal [old.url],result[:excluded_by_current_historical_evidence]
    assert_equal [],result[:missing_urls]
    assert_equal 2,@site.resource_list_exclusions.count
  end

  test "external ownership is explicit and acquisition remains target-scoped" do
    page=health_event(1)
    owner=Website.create!(name:"External saved list",seedurl:"external-saved")
    list(urls:[page.url],owner:owner,target:@site)
    assert_equal owner.id,saved[:lists].first[:owner_website_id]
    assert_equal 1,saved[:acquired_expected_count]
  end
end
