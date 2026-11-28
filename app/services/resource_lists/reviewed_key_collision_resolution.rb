# frozen_string_literal: true

require "date"

module ResourceLists
  # Pure QA fixture resolver for an ambiguous key reused by multiple events.
  # Every collided URL must be individually reviewed and explicitly mapped.
  # This is NOT an automatic image/date inference or a production import path.
  class ReviewedKeyCollisionResolution
    def self.call(pages:, collision_evidence:, review:)
      errors = []
      instructions = review.is_a?(Hash) ? review["resolutions"] : nil
      return { status: "invalid", errors: ["resolutions_must_be_an_array"], streams: nil } unless instructions.is_a?(Array)

      collisions = collision_evidence.fetch(:key_collisions)
      # A URL mapped to two image keys cannot be safely repaired by these
      # image-key-specific reviews.
      errors << "url_key_collision_not_supported" if collision_evidence.fetch(:url_collisions).any?
      unsafe = collision_evidence.fetch(:unsafe_keys)
      rows = pages.flat_map do |(lang, number), capture|
        next [] unless capture.fetch(:status) == "observed"
        capture.fetch(:cards).map { |card| { language: lang.to_s, page: number, key: card.fetch(:key), url: card.fetch(:url) } }
      end
      required = collisions.flat_map { |c| c.fetch(:entries) }.map { |row| [row[:language], row[:key], row[:url]] }.uniq
      replacements = {}
      used_derived_keys = []
      instructions.each_with_index do |item, index|
        unless item.is_a?(Hash) && item["ambiguous_key"].is_a?(String) &&
            item["event_date"].is_a?(String) && item["urls"].is_a?(Hash) &&
            item["urls"].keys.sort == %w[en fr]
          errors << "invalid_resolution: #{index}"
          next
        end
        key = item["ambiguous_key"]
        date = item["event_date"]
        unless date.match?(/\A\d{4}-\d{2}-\d{2}\z/) && (Date.iso8601(date).iso8601 == date rescue false)
          errors << "invalid_event_date: #{index}"
          next
        end
        errors << "resolution_not_for_ambiguous_key: #{key}" unless unsafe.include?(key)
        derived = "#{key}|event_date:#{date}"
        errors << "derived_key_collision: #{derived}" if used_derived_keys.include?(derived) ||
          rows.any? { |row| row[:key] == derived }
        used_derived_keys << derived
        %w[en fr].each do |lang|
          url = item["urls"][lang]
          tuple = [lang, key, url]
          errors << "resolution_url_not_observed: #{lang}:#{url}" unless url.is_a?(String) && required.include?(tuple)
          errors << "resolution_repeats_url: #{lang}:#{url}" if replacements.key?(tuple)
          replacements[tuple] = derived
        end
      end
      errors << "unreviewed_ambiguous_urls" unless required.sort == replacements.keys.sort
      errors << "extra_reviewed_urls" unless (replacements.keys - required).empty?
      return { status: "invalid", errors: errors.uniq, streams: nil } if errors.any?

      streams = %w[en fr].to_h do |lang|
        [lang, rows.select { |row| row[:language] == lang }.map do |row|
          { key: replacements.fetch([lang, row[:key], row[:url]], row[:key]), url: row[:url] }
        end]
      end
      { status: "reviewed_fixture", errors: [], streams: streams,
        reviewed_keys: used_derived_keys.sort, reviewed_urls: required.size,
        note: "Human-reviewed event-date discriminators from independent evidence; not automatically extracted from event cards." }
    end
  end
end
