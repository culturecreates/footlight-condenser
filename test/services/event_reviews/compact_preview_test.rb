require 'test_helper'

class EventReviews::CompactPreviewTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test 'compact layout retains order and matched content while reversibly folding empty media and navigation' do
    original = '<html><head></head><body><nav><a>Home</a></nav><h1 data-review-match="1">Title</h1><div class="video-wrapper" style="height:900px"></div><p data-review-match="2">Dates</p><div style="min-height:600px"></div><footer>Contact</footer></body></html>'
    before = original.dup
    compact = EventReviews::CompactPreview.new(original)
    parsed = Nokogiri::HTML(compact.html)
    assert_equal before, original
    assert_equal %w[Title Dates], parsed.css('[data-review-match]').map(&:text)
    assert_equal %w[Title Dates], parsed.css('body > [data-review-match]').map(&:text)
    assert_equal 4, parsed.css('details[data-review-collapsed]:not([open])').size
    assert parsed.at_css('details nav a')
    assert parsed.at_css('details .video-wrapper')
    assert parsed.at_css('details footer')
    assert_equal 4, compact.adjustments.size
  end

  test 'matched containers ancestors and children meaningful fallback and article headers never collapse' do
    html = '<html><head></head><body><nav><h1 data-review-match="1">Title</h1></nav><article><header>Event context</header></article><div data-review-match="2"><div class="spacer"></div></div><div class="video-wrapper">Tickets unavailable: contact venue</div><div class="video-wrapper"><p data-review-match="3">Price</p></div><div style="height:700px">Unmatched meaningful publisher text</div></body></html>'
    compact = Nokogiri::HTML(EventReviews::CompactPreview.new(html).html)
    assert_empty compact.css('[data-review-collapsed]')
    assert_equal ['Title', '', 'Price'], compact.css('[data-review-match]').map(&:text)
    assert_includes compact.text, 'contact venue'
  end

  test 'unavailable video caption and consent notice remain immediately readable while its original section is retained' do
    html = '<html><head></head><body><div class="publisher__video"><p>Photo © Publisher. Performers: Company.</p><button disabled>Accepter les cookies Youtube</button></div><div class="other__video"><p>' + ('Long publisher content. ' * 30) + '</p><button disabled>Play</button></div></body></html>'
    compact = Nokogiri::HTML(EventReviews::CompactPreview.new(html).html)
    summary = compact.at_css('details[data-review-collapsed] > summary')
    assert_includes summary.text, 'Photo © Publisher. Performers: Company.'
    assert_includes summary.text, 'Accepter les cookies Youtube'
    assert compact.at_css('details .publisher__video')
    assert_nil compact.at_css('details .other__video')
  end

  test 'unmatched Event headings and structured Dates survive chrome detection even when no Source matched them' do
    html = '<html><head></head><body><header><h1>Uncaptured Event title</h1><nav>Menu</nav></header><footer><time>2027-01-02</time></footer><nav><span itemprop="location">Uncaptured venue</span></nav></body></html>'
    compact = Nokogiri::HTML(EventReviews::CompactPreview.new(html).html)
    assert compact.at_css('body > header > h1')
    assert compact.at_css('body > footer > time')
    assert compact.at_css('body > nav > [itemprop="location"]')
    refute compact.at_css('[data-review-collapsed] h1')
  end
end
