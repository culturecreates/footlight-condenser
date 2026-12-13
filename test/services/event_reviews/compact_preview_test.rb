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
end
