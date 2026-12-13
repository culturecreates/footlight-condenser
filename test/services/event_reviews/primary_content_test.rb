require 'test_helper'

class EventReviews::PrimaryContentTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup do
    build_review_site
    @cache.update!(body: '<h1>Event</h1><p>2027-05-01T20:00:00-04:00</p>')
  end

  def content
    EventReviews::PrimaryContent.new(EventReviews::VisualCapture.new(@page))
  end

  test 'ten principal groups retain priority order and identical bilingual values combine without merging targets' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    fr_title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    en.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(selected_individual: false)
    english = @site.sources.create!(property: @title_property, selected: true, language: 'en', algorithm_value: 'xpath=//h1')
    en.statements.create!(source: english, cache: fr_title.cache, selected_individual: true, status: 'ok')
    review_capture(en)
    summary = content
    assert_equal %w[title photo description location dates type status attendance performer offer], summary.groups.map { |group| group[:key] }
    title = summary.groups.first
    assert_equal 1, title[:values].size
    assert_equal 2, title[:values].first.size
    assert_equal [@page.id, en.id].sort, title[:fields].map { |field| field[:statement].webpage_id }.sort
  end

  test 'Date summary preserves performance counts offsets duplicates unusual clocks and unknown timezone evidence' do
    @statement.update_columns(cache: ['2027-05-01T20:00:00-04:00', '2027-05-01T20:00:00-04:00', '2027-05-02T00:07:03-04:00', '2027-11-07T01:30:00-05:00', '2027-05-03', '2027-05-04T19:30:00'].to_json)
    summary = content.dates(@statement)
    assert_includes summary, '6 saved Date entries (4 timed)'
    assert_includes summary, '00:07:03'
    assert_includes summary, 'Off-hours / irregular'
    assert_includes summary, 'Offsets -04:00, -05:00'
    assert_includes summary, '1 duplicate entry'
    assert_includes summary, '1 without time'
    assert_includes summary, '1 unparsed / timezone unverified'
    assert_equal 6, JSON.parse(@statement.reload.cache).size
    @statement.update_columns(cache: '{"from":"2027-05-01","to":"2027-06-01"}')
    assert_includes content.dates(@statement), 'performance count unknown'
  end

  test 'shared secondary-language values are supplementary and never duplicate authoritative principal content' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    en.statements.find_by!(source: @statement.source).update_columns(cache: '["2030-01-01T01:00:00-05:00"]')
    review_capture(en)
    summary = content
    group = summary.groups.find { |item| item[:key] == 'dates' }
    assert_equal [@statement.id], group[:fields].map { |field| field[:statement].id }
    assert summary.secondary.any? { |field| field[:statement].webpage_id == en.id && field[:statement].source_id == @statement.source_id }
    assert_equal '["2030-01-01T01:00:00-05:00"]', en.statements.find_by!(source: @statement.source).reload.cache
  end

  test 'Location and performer names show saved linked labels rather than RDF identifiers or class names' do
    row = @page.statements.find_by!(source: @sources.fetch(@location_property))
    row.update_columns(cache: ['Publisher venue', 'Place', ['Maison symphonique · Montréal', 'https://example.org/K1']].to_json)
    assert_equal 'Maison symphonique · Montréal (publisher: Publisher venue)', content.text(row)
    refute_includes content.text(row), 'https://example.org/K1'
  end

  test 'saved enum names stay direct while their differing publisher inputs remain unchanged in evidence' do
    property = Property.create!(rdfs_class: @event_class, label: 'Event status', uri: 'http://schema.org/eventStatus', value_datatype: 'xsd:anyURI')
    source = @site.sources.create!(property: property, selected: true, language: '', algorithm_value: 'xpath=//status')
    raw = ['Old navigation text', 'EventStatusType', ['EventScheduled', 'https://schema.org/EventScheduled']].to_json
    row = @page.statements.create!(source: source, cache: raw, selected_individual: true, status: 'ok')
    assert_equal ['EventScheduled'], content.values(row)
    assert_equal raw, row.reload.cache
  end

  test 'nested empty missing required optional absence unavailable evidence and failed retained values stay distinct' do
    summary = content
    group = summary.groups.find { |item| item[:key] == 'dates' }
    field = group[:fields].sole
    @statement.update_columns(cache: '[[]]')
    field[:statement].reload
    assert_equal ['missing', 'Missing required value'], summary.state(field, group)
    assert_equal ['absence', 'Optional absence'], summary.state(field, group.merge(required: false))
    @statement.update_columns(cache: '["2027-05-01T20:00:00-04:00"]', fetch_provenance: {'attempt'=>{'result'=>'failed'}})
    field[:statement].reload
    assert_equal ['failure', 'Extraction failed · retained value'], summary.state(field, group)
    @statement.update_columns(fetch_provenance: {})
    field[:statement].reload
    evidence = Struct.new(:documents).new([{webpage_id:@page.id,state:'unavailable'}])
    assert_equal ['unavailable', 'Evidence unavailable'], EventReviews::PrimaryContent.new(EventReviews::VisualCapture.new(@page), evidence: {@statement.id=>evidence}).state(field, group)
  end

  test 'valid physical Location keeps its empty virtual alternative expected and document-level retention does not repeat per field' do
    virtual = Property.create!(rdfs_class: @event_class, label: 'VirtualLocation', uri: 'http://schema.org/virtualLocation')
    source = @site.sources.create!(property: virtual, selected: true, language: '', algorithm_value: 'xpath=//virtual')
    row = @page.statements.create!(source: source, cache: '[]', selected_individual: true, status: 'missing')
    summary = content
    group = summary.groups.find { |item| item[:key] == 'location' }
    field = group[:fields].find { |item| item[:statement].id == row.id }
    assert_equal ['absence', 'Expected alternative absence'], summary.state(field, group)
    refute summary.preview_values(group).flatten.include?(field)
    assert group[:fields].include?(field), 'Full evidence remains accessible'
    evidence = Struct.new(:documents).new([{webpage_id:@page.id,state:'retained_failure'}])
    state = EventReviews::PrimaryContent.new(EventReviews::VisualCapture.new(@page), evidence: {@statement.id=>evidence}).state({statement:@statement}, {required:true})
    assert_nil state, 'Document warning is represented once by the capture header'
  end

  test 'Photo thumbnails use only safe bounded saved raster evidence and never fetch image URLs or accept HTML SVG or failure bodies' do
    photo = Property.create!(rdfs_class: @event_class, label: 'Photo', uri: 'http://schema.org/image')
    source = @site.sources.create!(property: photo, selected: true, language: '', algorithm_value: 'xpath=//meta/@content')
    row = @page.statements.create!(source: source, cache: '["https://images.example/poster.png","https://images.example/second.png"]', selected_individual: true, status: 'ok')
    assert_equal 2, content.values(row).size
    Distillator::WringerEvidenceClient.expects(:new).never
    assert_nil content.thumbnail(row)
    asset = review_capture(Struct.new(:url).new('https://images.example/poster.png'), body: 'data:image/png;base64,iVBORw0KGgo=')
    assert_equal asset.body, content.thumbnail(row)
    version = EventReviews::Evidence.new(row).version
    asset.update!(body: '<svg>unsafe</svg>', html: '<svg>unsafe</svg>')
    assert_nil content.thumbnail(row)
    refute_equal version, EventReviews::Evidence.new(row).version
    asset.update!(body: 'data:image/png;base64,iVBORw0KGgo=', http_response_code: 404)
    assert_nil content.thumbnail(row)
  end

  test 'daily schedule grouping preserves gaps duplicates DST offsets unknown values and original order in saved evidence' do
    dates = ['2027-11-04T20:00:00-04:00', '2027-11-06T20:00:00-04:00', '2027-11-07T20:00:00-05:00', '2027-11-07T20:00:00-05:00', '2027-11-08T00:07:03-05:00', '2027-11-09', 'not a timestamp']
    @statement.update_columns(cache: dates.to_json)
    groups = content.schedules(@statement)
    assert_equal 3, groups.size
    assert_equal 5, groups.sum { |group| group[:performances] }
    assert_equal 'Nov 4, 6, 2027', groups.first[:range]
    assert_equal 2, groups.first[:days]
    assert groups.any? { |group| group[:times] == '20:00 -05:00 ×2' && group[:performances] == 2 }
    assert groups.any? { |group| group[:times] == '00:07:03 -05:00' }
    assert_includes content.dates(@statement, grouped: true), '3 daily schedules'
    assert_includes content.dates(@statement, grouped: true), '1 unparsed / timezone unverified'
    assert_equal '7 entries / 5 timed · 3 daily schedules', content.date_heading(@statement)
    refute_includes content.dates(@statement, grouped: true, details_only: true), '3 daily schedules'
    assert_includes content.dates(@statement, grouped: true, details_only: true), '00:07:03'
    assert_equal dates, JSON.parse(@statement.reload.cache)
  end

  test 'saved entity labels and publisher biographies stay separate without inventing or correcting names' do
    row = @page.statements.find_by!(source: @sources.fetch(@location_property))
    raw = ['Company A Founded in 1972, this is additional publisher biographical text with its own wording.', 'Person', ['Company A', 'https://example.org/A']].to_json
    row.update_columns(cache: raw)
    entity = content.entities(row).sole
    assert_equal 'Company A', entity[:name]
    assert_includes entity[:publisher_metadata], 'Founded in 1972'
    refute entity[:suspicious]
    row.update_columns(cache: ['A name mixed with a biography. ' * 15].to_json)
    assert content.entities(row).sole[:suspicious]
    assert_equal 'A name mixed with a biography. ' * 15, content.entities(row).sole[:name]
    assert_equal ['A name mixed with a biography. ' * 15], JSON.parse(row.reload.cache)
  end
end
