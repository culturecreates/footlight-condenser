require 'test_helper'

class EventReviews::CaptureSignalsTest < ActiveSupport::TestCase
  test 'capture warnings distinguish challenges soft404 landing redirects and incomplete rendering without certifying normal content' do
    normal = { original_url: 'https://publisher.example/fr/event', final_url: 'https://publisher.example/fr/event', title: 'A dance performance', text: 'A detailed performance listing. ' * 10 }
    cases = [
      [{}, nil],
      [{ title: 'Just a moment', text: 'Checking your browser' }, 'challenge'],
      [{ title: 'Page introuvable' }, 'soft 404'],
      [{ final_url: 'https://publisher.example/' }, 'landing'],
      [{ final_url: 'https://other.example/event' }, 'host'],
      [{ text: '', script_count: 2 }, 'client rendering'],
      [{ final_url: nil }, 'not recorded']
    ]
    cases.each do |changes, expected|
      result = EventReviews::CaptureSignals.call(**normal.merge(changes))
      expected ? assert(result.any? { |warning| warning.include?(expected) }, [expected, result].inspect) : assert_empty(result)
    end
  end
end
