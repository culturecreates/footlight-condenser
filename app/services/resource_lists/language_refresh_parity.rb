# frozen_string_literal: true

module ResourceLists
  # Compare two independently completed one-language ResourceList imports.
  # This is a parity diagnostic, NOT a proof that particular EN/FR URLs are
  # translations. Those relationships still require the explicit URI key and
  # independent Dates verification in the pairing gate.
  class LanguageRefreshParity
    Result = Data.define(:status, :counts, :dates, :errors) do
      def passed? = status == "passed"
    end

    MAX_SKEW = 30.minutes
    MAX_AGE = 48.hours

    def self.call(fr_run:, en_run:, now: Time.current)
      errors = []
      fr = inventory(fr_run, "fr", now, errors)
      en = inventory(en_run, "en", now, errors)
      if fr_run.website_id != en_run.website_id
        errors << "Refresh receipts belong to different Websites"
      end
      if (fr_run.created_at - en_run.created_at).abs > MAX_SKEW
        errors << "Language refreshes are not contemporaneous"
      end

      counts = { fr: fr[:count], en: en[:count],
        fr_excluded: fr[:excluded], en_excluded: en[:excluded] }
      dates = { fr: fr[:flat_dates], en: en[:flat_dates],
        fr_per_event: fr[:per_event], en_per_event: en[:per_event] }

      errors << "Different current Event counts: FR=#{fr[:count]}, EN=#{en[:count]}" unless fr[:count] == en[:count]
      errors << "Different confirmed-past exclusions" unless fr[:excluded] == en[:excluded]
      errors << "Different ordered Dates lists" unless fr[:flat_dates] == en[:flat_dates]
      errors << "Different per-Event Dates multisets" unless fr[:per_event] == en[:per_event]
      Result.new(status: errors.empty? ? "passed" : "needs_review", counts: counts, dates: dates, errors: errors.uniq)
    end

    def self.inventory(run, language, now, errors)
      empty = { count: 0, excluded: 0, flat_dates: [], per_event: [] }
      unless run.status == "imported" && run.completed_at && run.created_at &&
          run.created_at >= now - MAX_AGE && run.completed_at <= now + 1.minute
        errors << "#{language.upcase} lacks a recent, fully imported ResourceList receipt"
        return empty
      end
      details = run.details
      unless details.is_a?(Hash) && details.dig("snapshot", "status") == "complete_capture" &&
          details.dig("snapshot", "candidates").is_a?(Array) && details["date_evidence"].is_a?(Hash)
        errors << "#{language.upcase} lacks a complete discovery and Dates receipt"
        return empty
      end
      candidates = details.dig("snapshot", "candidates")
      unless candidates.all? { |candidate| candidate.is_a?(Hash) && candidate["language"] == language }
        errors << "#{language.upcase} is not an independent single-language capture"
        return empty
      end
      excluded = details.fetch("excluded_urls", [])
      held = details.fetch("held_candidates", {})
      unless excluded.is_a?(Array) && held.is_a?(Hash) && held.empty? &&
          candidates.map { |candidate| candidate["discovered_url"] }.uniq.size == candidates.size
        errors << "#{language.upcase} contains held or duplicated Event candidates"
        return empty
      end
      if (excluded - candidates.map { |candidate| candidate["discovered_url"] }).any?
        errors << "#{language.upcase} has exclusions not present in discovery"
        return empty
      end
      dates = []
      candidates.each do |candidate|
        url = candidate["discovered_url"]
        next if excluded.include?(url)
        evidence = details["date_evidence"][url]
        values = evidence.is_a?(Hash) ? evidence["dates"] : nil
        unless evidence.is_a?(Hash) && evidence["status"] == "dated" && values.is_a?(Array) &&
            values.any? && SavedEventDates.parse(JSON.generate(values))&.fetch(:date_values) == values.sort
          errors << "#{language.upcase} has missing, invalid or unverified Dates: #{url}"
          next
        end
        dates << values.sort
      end
      count = candidates.size - excluded.size
      errors << "#{language.upcase} has incomplete Event Dates coverage" unless dates.size == count
      errors << "#{language.upcase} has no current Events" if count.zero?
      { count: count, excluded: excluded.size,
        flat_dates: dates.flatten.sort, per_event: dates.sort_by { |values| JSON.generate(values) } }
    end
    private_class_method :inventory
  end
end
