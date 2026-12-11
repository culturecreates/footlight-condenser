# frozen_string_literal: true

module EventLifecycle
  # Observations come from the existing DSL; classification never parses HTML.
  class Classifier
    Decision = Data.define(:decision, :reason, :policy_digest, :marker_positive)

    def self.call(policy:, language:, status:, dates:, marker_values:, today: Time.zone.today)
      config = policy.configuration
      marker = config.fetch("mode") == "publisher_marker" ? policy.marker(language) : policy.markers[language]
      positive = marker && Array(marker_values).any? { |value| marker.fetch("equals").include?(value) }
      decide = ->(decision, reason) { Decision.new(decision: decision, reason: reason, policy_digest: policy.digest, marker_positive: !!positive) }
      unless %w[dated undated].include?(status.to_s) && dates.is_a?(Array) &&
          ((status.to_s == "undated" && dates.empty?) || (status.to_s == "dated" && dates.any?))
        return decide.call("hold", "invalid_or_failed_dates_extraction")
      end
      if dates.any?
        parsed = ResourceLists::SavedEventDates.parse(JSON.generate(dates))
        return decide.call("hold", "invalid_dates") unless parsed && parsed[:date_count] <= ResourceLists::StrictPairingVerification::MAX_DATES
        if dates.any? { |value| Date.iso8601(value[0, 10]) >= today }
          return decide.call(positive ? "hold" : "retain", positive ? "publisher_past_conflicts_with_future_dates" : "current_or_future_dates")
        end
      end
      if config.fetch("mode") == "past_dates"
        return decide.call(dates.any? ? "exclude" : "hold", dates.any? ? "verified_complete_past_dates" : "dates_missing")
      end
      return decide.call("hold", "publisher_past_marker_not_observed") unless positive
      return decide.call("hold", "undated_policy_requires_review") if dates.empty? && config.fetch("undated") != "allow_with_marker"
      decide.call("exclude", dates.empty? ? "publisher_past_marker_with_successfully_empty_dates" : "publisher_past_marker_and_past_dates")
    rescue Policy::Invalid
      raise
    rescue Date::Error, TypeError
      decide.call("hold", "invalid_dates")
    end
  end
end
