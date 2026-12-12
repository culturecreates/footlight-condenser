require 'test_helper'

class EventReviewsHelperTest < ActionView::TestCase
  include EventReviewsHelper

  test 'date presentation preserves explicit offsets and never invents a timezone for date-only or malformed input' do
    assert_includes event_review_date('2027-05-01T20:00:00-04:00'), '20:00:00 -04:00'
    assert_includes event_review_date('2027-05-01'), 'time/timezone not supplied'
    assert_includes event_review_date('2027-05-01T20:00:00'), 'not verified'
    assert_includes event_review_date('2027-99-99'), 'unrecognized saved Date'
  end

  test 'image comparison admits only bounded safe inline formats and entity structure stays typed' do
    assert_nil event_review_inline_image('https://publisher.example/image.jpg')
    assert_nil event_review_inline_image('data:image/svg+xml;base64,AAAA')
    assert_nil event_review_inline_image('javascript:alert(1)')
    assert_equal 'data:image/png;base64,AAAA', event_review_inline_image('data:image/png;base64,AAAA')
    value = ['PdA', 'Place', ['Place des Arts · Montréal', 'https://example.org/venue']]
    assert_equal [value], event_review_entity_values(value)
    assert_nil event_review_entity_values(['Venue', 'Place', 'untyped URI'])
  end
  test 'enum presentations are readable without guessing unknown or multiple saved outcomes' do
    assert_equal 'EventScheduled (publisher: old navigation text)', event_review_primary_text('EventScheduled (publisher: old navigation text)', 'Event status')
    assert_equal 'Scheduled', event_review_primary_text('EventScheduled', 'Event status')
    assert_equal 'In person', event_review_primary_text('https://schema.org/OfflineEventAttendanceMode', 'Attendance mode')
    assert_equal 'EventScheduled / EventCancelled', event_review_primary_text('EventScheduled / EventCancelled', 'Event status')
    assert_equal 'Unrecognized publisher status', event_review_primary_text('Unrecognized publisher status', 'Event status')
    assert_equal 'EventScheduled', event_review_primary_text('EventScheduled', 'Description')
  end

end
