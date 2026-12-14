require 'test_helper'
class GuidedReviews::ConvergenceTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names=[]
  setup { build_review_site }
  def payload(review='full')
    GuidedReviews::Queue.new(@site,mode:'selected',review:review).send(:event,[@page])
  end
  test 'quick and full preserve ordered groups without constructing publisher projections or changing records' do
    EventReviews::VisualCapture.expects(:new).never
    SourceTests::CachedRun.expects(:call).never
    before=Statement.order(:id).map(&:attributes)
    assert_equal %w[Title Image Description Location Dates],payload('quick')[:steps].map { |s| s[:label] }.uniq
    assert_equal ['Title','Image','Description','Location','Dates','Type','Status','Attendance','Performer','AggregateOffer'],payload[:steps].map { |s| s[:label] }.uniq
    assert_equal before,Statement.order(:id).map(&:attributes)
  end
  test 'grouped Dates retain multiplicity offsets raw values and manual protection' do
    raw=['2027-05-01T20:00:00-04:00','2027-05-01T20:00:00-04:00','2027-05-02T00:07:03-04:00']
    @statement.update_columns(cache:raw.to_json,manual:true)
    step=payload[:steps].find { |s| s[:statement_id]==@statement.id }
    assert_equal raw,step[:values]
    assert_equal 3,step[:presentation][:schedules].sum { |s| s[:performances] }
    assert_match '×2',step[:presentation][:schedules].first[:times]
    assert step[:manual]
    assert_equal raw.to_json,@statement.reload.cache
  end
  test 'bilingual descriptions keep their document and shared Dates remain default-language owned' do
    en=health_event(2,rdf_uri:@page.rdf_uri,language:'en')
    property=Property.create!(rdfs_class:@event_class,label:'Description',uri:'urn:test:description')
    %w[fr en].each do |language|
      source=@site.sources.create!(property:property,selected:true,language:language,algorithm_value:'xpath=//p')
      (language=='fr' ? @page : en).statements.create!(source:source,selected_individual:true,cache:language,status:'ok')
    end
    event=GuidedReviews::Queue.new(@site,review:'full').send(:event,[@page,en])
    descriptions=event[:steps].select { |s| s[:label]=='Description' }
    assert_equal [@page.url,en.url],descriptions.map { |s| s[:document_url] }
    assert event[:steps].select { |s| s[:label]=='Dates' }.all? { |s| s[:document_url]==@page.url }
  end
  test 'Price presents qualifiers and recorded additional inputs without inventing a selector stage' do
    property=Property.create!(rdfs_class:@event_class,label:'Price description',uri:'urn:test:price')
    source=@site.sources.create!(property:property,selected:true,language:'',algorithm_value:'url="https://tickets.example";xpath=//p')
    row=@page.statements.create!(source:source,selected_individual:true,cache:'Taxes included',status:'ok')
    cache=review_capture(Struct.new(:url).new('https://tickets.example'),body:'<p>Taxes included</p>')
    receipt=->(c){{'identity'=>Digest::SHA256.hexdigest(c.normalized_url),'fingerprint'=>Digest::SHA256.hexdigest(c.body),'cache_id'=>c.id}}
    row.update_columns(fetch_provenance:{'saved'=>{'primary'=>receipt.call(@cache),'dependencies'=>[receipt.call(cache)]}})
    step=payload[:steps].find { |s| s[:statement_id]==row.id }
    assert_equal 'Price qualifier',step[:presentation][:field_label]
    assert_empty step[:selectors]
    assert_equal 'recorded_capture',step[:additional_inputs].sole['state']
    assert_equal cache.normalized_url,step[:additional_inputs].sole['url']
  end
  test 'invalid Source expansion retains inspectable values instead of blocking the Event' do
    Dsl::LibraryExpander.stubs(:call).raises(Dsl::LibraryExpander::Error,'Unavailable fixture')
    event=payload
    assert_equal @page.id,event[:id]
    dates=event[:steps].find { |s| s[:label]=='Dates' }
    assert dates[:values].any?
    assert_empty dates[:selectors]
    assert_match 'Source expansion unavailable',dates[:notes].join
  end
  test 'offer fields form one presentation with their individual evidence preserved' do
    rows=['Price','AggregateOffer type'].map do |label|
      property=Property.create!(rdfs_class:@event_class,label:label,uri:"urn:test:#{label.parameterize}")
      source=@site.sources.create!(property:property,selected:true,language:'',algorithm_value:'xpath=//p')
      @page.statements.create!(source:source,selected_individual:true,cache:label=='Price' ? '32.00' : 'Paid',status:'ok')
    end
    offers=payload[:steps].select { |step| step[:label]=='AggregateOffer' }
    assert_equal 1,offers.size
    assert_includes offers.sole[:presentation][:summary].lines.map(&:strip),'Price: 32.0'
    assert_equal '32.00',rows.first.reload.cache
    assert_match 'Paid',offers.sole[:presentation][:summary]
    assert_equal rows.map(&:id),offers.sole[:evidence][:fields].map { |e| e[:statement_id] }
  end
  test 'extended mode includes remaining applicable Properties without changing quick review' do
    property=Property.create!(rdfs_class:@event_class,label:'Audience',uri:'urn:test:audience')
    source=@site.sources.create!(property:property,selected:true,language:'',algorithm_value:'xpath=//p')
    @page.statements.create!(source:source,selected_individual:true,cache:'General audience',status:'ok')
    Statements::RefreshWebpageStatementsService.stubs(:property_ids_for_class_name).with('Event',[]).returns([property.id])
    assert_includes payload('extended')[:steps].map { |s| s[:label] },'Audience'
    refute_includes payload('quick')[:steps].map { |s| s[:label] },'Audience'
  end

end
