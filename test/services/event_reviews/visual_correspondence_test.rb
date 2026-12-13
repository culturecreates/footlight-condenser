require 'test_helper'

class EventReviews::VisualCorrespondenceTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  def field(label, cache, algorithm, html)
    property = Property.find_or_create_by!(rdfs_class: @event_class, label: label) { |p| p.uri = "urn:correspondence:#{label}" }
    source = @site.sources.create!(property: property, selected: true, language: '', algorithm_value: algorithm)
    row = @page.statements.create!(source: source, selected_individual: true, cache: cache, status: 'ok')
    @cache.update!(body: html)
    [row, EventReviews::VisualCapture.new(@page)]
  end

  test 'actual Facebook filter idioms discard publisher and share links and paint only the retained artist URL' do
    row, result = field('Facebook link', '["https://facebook.com/artist"]',
      'xpath=//a/@href;ruby=$array.select{|e| e =~ /facebook/}.reject{|e| e =~ /sharer|anse.anse/};ruby=$array.length > 1 ? $array.uniq : $array',
      '<main><a id="artist" href="https://facebook.com/artist">Artist</a><a id="publisher" href="https://facebook.com/dansedanse">Publisher</a><a id="share" href="https://facebook.com/sharer/artist">Share</a><a href="https://other.example">Other</a></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:outlined]
    html = Nokogiri::HTML(result.html)
    assert_match 'outline:', html.at_css('#artist')['style']
    assert_nil html.at_css('#publisher')['style']
    assert_nil html.at_css('#share')['style']
    assert mapped[:diagnostics].any? { |d| d[:kind] == 'filtered_candidate' }
    assert_equal 2, mapped[:recognitions].grep(/Literal (select|reject)/).size
  end

  test 'actual Title substitutions match retained metadata and corroborate the event heading rather than navigation' do
    row, result = field('Title', 'A faithful concert',
      %q{xpath=//meta[@property="og:title"]/@content;ruby=$array.map{|e| e.gsub(/Place des Arts \| /,'')}.map{|e| e.gsub(/ \|.*/,'')}},
      '<html><head><meta property="og:title" content="Place des Arts | A faithful concert | Tickets"></head><body><header><h1>A faithful concert</h1></header><main><h1 id="actual">A faithful concert</h1><p>A different concert</p></main></body></html>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:metadata]
    assert_equal 'Place des Arts | A faithful concert | Tickets', result.metadata.fetch(row.id).sole[:value]
    assert_equal 1, mapped[:outlined]
    assert_equal %w[corroborating_visible direct_input], mapped[:correspondences].map { |m| m[:kind] }.sort
    assert mapped[:recognitions].include?('Literal gsub normalization')
  end

  test 'unknown Ruby is never run and approximate text stays diagnostic instead of acquiring misleading borders' do
    File.expects(:write).never
    SourceTests::CachedRun.expects(:call).never
    row, result = field('Description', 'A retained description with independent meaning and exact publisher words.',
      'xpath=//p;ruby=File.write("/tmp/must-not-run", "x");ruby=unknown($array)',
      '<main><p id="correct">A retained description with independent meaning and exact publisher words.</p><p id="partial">A retained description</p><p id="wrong">A different unrelated description with plausible wording.</p></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:outlined]
    assert mapped[:diagnostics].any? { |d| d[:kind] == 'approximate' }
    assert mapped[:correspondences].all? { |m| m[:confidence] == 'saved_value_match' }
    assert_nil Nokogiri::HTML(result.html).at_css('#partial')['style']
    assert_nil Nokogiri::HTML(result.html).at_css('#wrong')['style']
  end

  test 'Photo URLs and structured Location evidence use strict corresponding inputs not arbitrary nearby text' do
    row, result = field('Photo', 'https://publisher.example/right.jpg', 'xpath=//meta/@content',
      '<html><head><meta content="https://publisher.example/wrong.jpg"><meta content="https://publisher.example/right.jpg"></head><body><img id="right" src="https://publisher.example/right.jpg"><img id="wrong" src="https://publisher.example/wrong.jpg"></body></html>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:metadata]
    assert_equal 1, mapped[:outlined]
    # Compact layout may bound every unavailable image, but must never assign
    # a correspondence to an unrelated URL. The original projection stays intact.
    unrelated = Nokogiri::HTML(result.html).at_css('#wrong')
    assert_nil unrelated['data-review-match']
    refute_match(/outline\s*:/, unrelated['style'].to_s)
    assert_nil Nokogiri::HTML(result.original_html).at_css('#wrong')['style']
    location, result = field('Location', '["Verified Hall","Place",["Canonical Hall","urn:hall"]]', 'xpath=//script[@type="application/ld+json"];ruby=JSON.parse($array.first)',
      '<html><head><script type="application/ld+json">{"name":"Verified Hall"}</script></head><body><main><h1>Verified Hall</h1><address id="venue">Verified Hall</address><section class="list-events__infos"><div class="location">Verified Hall</div></section></main></body></html>')
    mapped = result.fields.find { |f| f[:statement].id == location.id }
    assert_equal 1, mapped[:outlined]
    assert_equal 'corroborating_visible', mapped[:correspondences].sole[:kind]
    assert_nil Nokogiri::HTML(result.html).at_css('h1')['style']
  end

  test 'Dates keep local timestamp semantics while date-only candidates cannot prove the performance time' do
    row, result = field('Dates', '["2027-05-01T20:00:00-04:00"]', 'xpath=//time;ruby=uninterpreted($array)',
      '<main><time id="correct">1 mai 2027 20h00</time><time id="day-only">2027-05-01</time><time id="wrong">2 mai 2027 20h00</time></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:outlined]
    assert mapped[:diagnostics].any? { |d| d[:kind] == 'approximate' }
    assert_nil Nokogiri::HTML(result.html).at_css('#wrong')['style']
    assert_nil Nokogiri::HTML(result.html).at_css('#day-only')['style']
  end

  test 'actual Price literal normalization does not match the same number inside an unrelated Date' do
    row, result = field('Price', '35.00', %q{xpath=//span[@class='price'];ruby=$array.map{|e| e.gsub(/\$/,'').gsub(/,/,'.').squish}.uniq},
      '<main><span class="price" id="correct">35,00 $</span><span class="price" id="wrong">45,00 $</span><time>2035-01-01</time></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:outlined]
    assert_equal 'recognized_filter_and_saved_value', mapped[:correspondences].sole[:confidence]
    assert_nil Nokogiri::HTML(result.html).at_css('#wrong')['style']
  end
  test 'split local Date and time inputs match only inside their own bounded performance row' do
    row, result = field('Dates', '["2027-05-01T20:00:00-04:00"]', 'xpath=//h6 | //span[@class="hour"];ruby=uninterpreted_pairing($array)',
      '<main><div class="representation"><h6 id="day">1 mai 2027</h6><span class="hour" id="clock">20h00</span></div><div class="representation"><h6 id="other-day">2 mai 2027</h6><span class="hour" id="wrong-clock">18h00</span></div></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 2, mapped[:outlined]
    assert mapped[:correspondences].all? { |m| m[:confidence] == 'local_date_time_context_offset_not_visibly_verified' }
    assert_nil Nokogiri::HTML(result.html).at_css('#other-day')['style']
    assert_nil Nokogiri::HTML(result.html).at_css('#wrong-clock')['style']
  end

  test 'simple currency normalization supports an unknown price transformation without interpreting its Ruby' do
    row, result = field('Price', '35.00', 'xpath=//p[@class="price"];ruby=arbitrary_price_code($array)',
      '<main><p class="price" id="actual">À partir de 35,00 $</p><p class="price" id="other">45,00 $</p><p>2035 is a year</p></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:outlined]
    assert_equal [0], mapped[:correspondences].sole[:retained_indices]
    assert_nil Nokogiri::HTML(result.html).at_css('#other')['style']
  end

  test 'actual joined Description idiom maps all retained inputs while unrelated sections stay unpainted' do
    row, result = field('Description', 'First publisher paragraph. Second publisher paragraph.', 'xpath_sanitize=//div[@class="event-fulltext"];ruby=$array.join.squish',
      '<main><div class="event-fulltext" id="first">First publisher paragraph.</div><div class="event-fulltext" id="second">Second publisher paragraph.</div><div id="unrelated">Related events and navigation.</div></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 2, mapped[:outlined]
    assert mapped[:correspondences].all? { |m| m[:confidence] == 'joined_inputs_match_saved_value' }
    assert_nil Nokogiri::HTML(result.html).at_css('#unrelated')['style']
  end

  test 'actual day-seven versus day-twenty-seven collision never claims the wrong retained performance' do
    row, result = field('Dates', '["2026-11-07T20:00:00-05:00","2026-11-27T20:00:00-05:00"]', 'xpath=//h6 | //span[@class="hour"];ruby=unknown($array)',
      '<main><div><h6>Vendredi 27 novembre 2026</h6><span class="hour">20h00</span></div></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 2, mapped[:outlined]
    assert mapped[:correspondences].all? { |match| match[:retained_indices] == [1] }
  end

  test 'known rejected door time cannot return through the supplementary context layer' do
    row, result = field('Dates', '["2026-11-20T19:00:00-05:00"]', 'xpath=//ul/li;ruby=$array.reject{ |e| e.include? "Porte"}.join(" ")',
      '<main><ul class="show_times__wrapper"><li>Le 20 novembre 2026</li><li>Porte 19h00</li><li>Spectacle 20h00</li></ul></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 0, mapped[:outlined]
    assert mapped[:recognitions].include?('Literal reject includes "Porte"')
  end

  test 'a direct visible Venue input prevents supplementary matches on unrelated event cards with the same Venue' do
    row, result = field('Location', '["Verified Hall","Place"]', 'xpath=//a[@class="venue"]',
      '<main><a class="venue" id="actual">Verified Hall</a><section><ul><li><div class="location" id="other-event">Verified Hall</div></li></ul></section></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:outlined]
    assert_equal 'direct_input', mapped[:correspondences].sole[:kind]
    assert_nil Nokogiri::HTML(result.html).at_css('#other-event')['style']
  end

  test 'actual guarded Photo first-input idiom selects one retained metadata input and hides duplicates' do
    row, result = field('Photo', 'https://publisher.example/poster.webp', 'xpath=//source/@data-srcset;ruby=$array.kind_of?(Array) ? ($array.length > 0 ? $array.first : "") : $array',
      '<main><picture><source data-srcset="https://publisher.example/poster.webp"><source data-srcset="https://publisher.example/poster.webp"></picture></main>')
    mapped = result.fields.find { |f| f[:statement].id == row.id }
    assert_equal 1, mapped[:metadata]
    assert_equal 0, mapped[:outlined], 'Source elements are intrinsically non-visible'
    assert_includes mapped[:recognitions], 'First input'
    assert_equal 'filtered_candidate', mapped[:diagnostics].sole[:kind]
  end

  test 'unrelated Ruby receivers and code-looking string literals cannot manufacture visual correspondence' do
    ['xpath=//h1;ruby=$array.map{|e| unrelated.gsub(/Wrong/, "Retained")}',
     'xpath=//h1;ruby=$array.map{|e| "e.gsub(/Wrong/, Retained)"}',
     'xpath=//h1;ruby=$array.map{|e| false ? e.gsub(/Wrong/, "Retained") : e}'].each do |algorithm|
      row, result = field('Title', 'Retained', algorithm, '<main><h1>Wrong</h1></main>')
      mapped = result.fields.find { |f| f[:statement].id == row.id }
      assert_equal 0, mapped[:outlined]
      assert_empty mapped[:recognitions]
    end
  end

end
