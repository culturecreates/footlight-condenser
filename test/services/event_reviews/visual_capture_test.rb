require 'test_helper'

class EventReviews::VisualCaptureTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup do
    build_review_site
    @sources.fetch(@title_property).update!(algorithm_value: 'xpath=//h1')
    @statement.source.update!(algorithm_value: 'xpath=//p[@class="dates"];ruby=$array.map{|v| v.strip}')
    @sources.fetch(@location_property).update!(algorithm_value: 'xpath=//p[@class="venue"]')
    @html = '<html><head><style>h1{font-size:24px}</style></head><body><h1>Event 1</h1><p class="dates">2027-05-01T20:00:00-04:00</p><p class="venue">Venue</p><div class="description">Description française</div></body></html>'
    @cache.update!(body: @html)
  end

  test 'all directly mapped fields have simultaneous vivid borders matching value-card colors without DSL execution' do
    SourceTests::CachedRun.expects(:call).never
    before = Statement.order(:id).map(&:attributes)
    preview = EventReviews::VisualCapture.new(@page)
    document = Nokogiri::HTML(preview.html)
    %w[Title Dates Location].each do |label|
      field = preview.fields.find { |item| item[:statement].source.property.label == label }
      assert_equal 1, field[:outlined]
      assert document.css('[style]').any? { |node| node['style'].include?(field[:color]) }
      assert_match /100%,38%/, field[:color]
    end
    assert preview.fields.find { |item| item[:statement].id == @statement.id }[:warnings].any? { |warning| warning.include?('transformations') }
    assert_equal before, Statement.order(:id).map(&:attributes)
  end

  test 'overlapping visible inputs retain both labels and repeated metadata is grouped without hiding its values' do
    @sources.fetch(@location_property).update!(algorithm_value: 'xpath=//h1')
    @page.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(cache: 'Venue')
    @html = @html.sub('<h1>Event 1</h1>', '<h1>Venue</h1>')
    photo = Property.create!(rdfs_class: @event_class, label: 'Photo', uri: 'http://schema.org/image')
    source = @site.sources.create!(property: photo, selected: true, language: '', algorithm_value: 'xpath=//meta/@content')
    @page.statements.create!(source: source, cache: ['https://publisher.example/first.jpg','https://publisher.example/second.jpg'].to_json, selected_individual: true, status: 'ok')
    @cache.update!(body: @html.sub('<head>', '<head><meta content="https://publisher.example/first.jpg"><meta content="https://publisher.example/second.jpg">'))
    preview = EventReviews::VisualCapture.new(@page)
    html = Nokogiri::HTML(preview.html)
    assert_includes html.at_css('h1')['title'], 'Title'
    assert_includes html.at_css('h1')['title'], 'Location'
    assert_includes html.at_css('h1')['style'], '6px'
    assert_equal %w[https://publisher.example/first.jpg https://publisher.example/second.jpg], preview.metadata.values.flatten.map { |item| item[:value] }
    assert_empty html.css('section details')
  end

  test 'shared fields only map on default language while each description maps only on its own page' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    review_capture(en, body: @html.sub('Description française', 'English description'))
    property = Property.create!(rdfs_class: @event_class, label: 'Description', uri: 'http://schema.org/description')
    descriptions = %w[fr en].map do |lang|
      source = @site.sources.create!(property: property, selected: true, language: lang, algorithm_value: 'xpath=//div[@class="description"]')
      (lang == 'fr' ? @page : en).statements.create!(source: source, cache: lang == 'fr' ? 'Description française' : 'English description', selected_individual: true, status: 'ok')
    end
    fr_preview = EventReviews::VisualCapture.new(@page)
    en_preview = EventReviews::VisualCapture.new(en)
    assert_equal 1, fr_preview.fields.find { |field| field[:statement].id == descriptions[0].id }[:outlined]
    assert_equal 0, fr_preview.fields.find { |field| field[:statement].id == descriptions[1].id }[:outlined]
    assert_equal 1, en_preview.fields.find { |field| field[:statement].id == descriptions[1].id }[:outlined]
    assert_equal 0, en_preview.fields.find { |field| field[:statement].id == @statement.id }[:outlined]
    assert_equal fr_preview.fields.find { |field| field[:statement].id == descriptions[0].id }[:color], en_preview.fields.find { |field| field[:statement].id == descriptions[1].id }[:color]
  end

  test 'metadata strip is explicitly distinct and publisher scripts navigation frames and remote assets are inert' do
    property = Property.create!(rdfs_class: @event_class, label: 'Photo', uri: 'http://schema.org/image')
    source = @site.sources.create!(property: property, selected: true, language: '', algorithm_value: 'xpath=//meta[@property="og:image"]/@content')
    @page.statements.create!(source: source, cache: 'https://publisher.example/photo.jpg', selected_individual: true, status: 'ok')
    @cache.update!(body: @html.sub('<head>', '<head><meta property="og:image" content="https://publisher.example/photo.jpg"><meta http-equiv="refresh" content="0;url=https://blocked.example"><link rel="stylesheet" href="https://blocked.example/a.css"><base href="https://blocked.example">').sub('</body>', '<script>alert(1)</script><img src="https://blocked.example/image" srcset="https://blocked.example/x 2x" onerror="alert(2)"><iframe src="https://blocked.example"></iframe><a href="javascript:alert(3)">link</a><input autofocus onfocus="alert(4)"></body>'))
    preview = EventReviews::VisualCapture.new(@page)
    parsed = Nokogiri::HTML(preview.html)
    assert_empty parsed.css('script,iframe,link,base,[onclick],[onerror],[onfocus],[href],[srcset]')
    assert_empty parsed.css('img[src]')
    assert_equal "default-src 'none'", parsed.at_css('meta[http-equiv="Content-Security-Policy"]')['content'].split(';').first
    assert_equal ['https://publisher.example/photo.jpg'], preview.metadata.values.flatten.map { |item| item[:value] }
    photo = preview.fields.find { |field| field[:statement].source_id == source.id }
    assert_equal 1, photo[:metadata]
    assert_equal 0, photo[:outlined]
    assert parsed.css('input').all? { |node| node['disabled'] }
  end

  test 'context-changing invalid and missing selectors remain explicit rather than outlining the wrong node' do
    @statement.source.update!(algorithm_value: 'xpath=//h1;url=https://other.example;xpath=//p')
    field = EventReviews::VisualCapture.new(@page).fields.find { |item| item[:statement].id == @statement.id }
    assert_equal 0, field[:outlined]
    assert_match 'changes document context', field[:warnings].join
    @statement.source.update!(algorithm_value: 'xpath=//*[bad syntax')
    assert_match 'could not be mapped safely', EventReviews::VisualCapture.new(@page).fields.find { |item| item[:statement].id == @statement.id }[:warnings].join
    @statement.source.update!(algorithm_value: 'xpath=//nonexistent')
    assert_match 'No matching node', EventReviews::VisualCapture.new(@page).fields.find { |item| item[:statement].id == @statement.id }[:warnings].join
  end

  test 'missing captures and provisional identities do not manufacture a visual success' do
    @cache.destroy!
    assert_raises(EventReviews::VisualCapture::Unavailable) { EventReviews::VisualCapture.new(@page) }
    review_capture(@page)
    @page.update!(resource_list_identity_pending: true)
    assert_raises(EventReviews::VisualCapture::Unavailable) { EventReviews::VisualCapture.new(@page) }
  end

  test 'reversing the default language moves shared highlights with effective ownership and preserves identities' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    review_capture(en, body: @html)
    identities = @site.webpages.pluck(:id, :rdf_uri)
    @site.update!(default_language: 'en')
    english = EventReviews::VisualCapture.new(en)
    shared = english.fields.find { |field| field[:statement].source_id == @statement.source_id }
    assert_equal en.id, shared[:statement].webpage_id
    assert_equal 1, shared[:outlined]
    french = EventReviews::VisualCapture.new(@page)
    assert_equal 0, french.fields.find { |field| field[:statement].source_id == @statement.source_id }[:outlined]
    assert_equal identities, @site.webpages.pluck(:id, :rdf_uri)
  end

  test 'hidden inputs and attributes expose their values as non-visible evidence without inventing visible text' do
    @statement.source.update!(algorithm_value: 'xpath=//input[@type="hidden"]/@value')
    @statement.update_columns(cache: '["2027-05-01"]')
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: '["https://publisher.example/venue","Place"]')
    @sources.fetch(@location_property).update!(algorithm_value: 'xpath=//a/@href')
    @cache.update!(body: '<input type="hidden" value="2027-05-01"><a href="https://publisher.example/venue">Venue details</a>')
    preview = EventReviews::VisualCapture.new(@page)
    dates = preview.fields.find { |field| field[:statement].id == @statement.id }
    assert_equal 0, dates[:outlined]
    assert_equal 1, dates[:metadata]
    location = preview.fields.find { |field| field[:statement].source.property_id == @location_property.id }
    assert_equal 1, location[:outlined]
    assert_equal 1, location[:metadata]
    assert_includes preview.metadata.values.flatten.map { |item| item[:value] }, '2027-05-01'
    assert_includes preview.metadata.values.flatten.map { |item| item[:value] }, 'https://publisher.example/venue'
  end
  test 'inert preview hides only empty loading covers and preserves the original capture and all matched content' do
    original = @html.sub('<body>', '<body><div class="loader"><span>Chargement…</span></div>')
    @cache.update!(body: original)
    before = @cache.reload.attributes
    preview = EventReviews::VisualCapture.new(@page)
    assert_nil Nokogiri::HTML(preview.html).at_css('.loader')
    assert_equal 1, preview.presentation_adjustments.size
    assert_includes preview.document.content, 'Chargement'
    assert_equal before, @cache.reload.attributes
    assert_includes Nokogiri::HTML(preview.html).at_css('h1')['style'], 'outline:'
    @cache.update!(body: @html.sub('<h1>', '<div class="loader"><h1>').sub('</h1>', '</h1></div>'))
    protected = EventReviews::VisualCapture.new(@page)
    assert Nokogiri::HTML(protected.html).at_css('.loader h1')
    assert_empty protected.presentation_adjustments
    @cache.update!(body: @html.sub('<body>', '<body><div class="loading-overlay">Access denied</div>'))
    challenge = EventReviews::VisualCapture.new(@page)
    assert Nokogiri::HTML(challenge.html).at_css('.loading-overlay')
    assert_empty challenge.presentation_adjustments
  end

end
