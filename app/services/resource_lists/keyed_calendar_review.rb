# frozen_string_literal: true

module ResourceLists
  # Diagnose bilingual key groups independently, without altering the strict
  # KeyedCalendarAlignment contract used for all-or-nothing export/import.
  # Unkeyed items are never paired by position, title, or elimination.
  class KeyedCalendarReview
    Group = Struct.new(:key, :status, :urls, keyword_init: true)
    Result = Struct.new(:status, :groups, :unkeyed, :errors, keyword_init: true) do
      def candidates
        groups.select { |group| group.status == "candidate_pair" }
      end

      def audit_targets
        groups.reject { |group| group.status == "candidate_pair" } + unkeyed
      end
    end

    def self.call(streams:)
      new(streams: streams).call
    end

    def initialize(streams:)
      @streams = streams
    end

    def call
      raise ArgumentError, "streams must be an EN/FR hash" unless @streams.is_a?(Hash) &&
        @streams.keys.map(&:to_s).sort == %w[en fr]

      errors, unkeyed = [], []
      by_key = Hash.new { |hash, key| hash[key] = { "en" => [], "fr" => [] } }
      by_url = Hash.new { |hash, lang| hash[lang] = Hash.new { |urls, url| urls[url] = [] } }
      @streams.each do |language, records|
        lang = language.to_s
        unless records.is_a?(Array)
          errors << "invalid_records: #{lang}"
          next
        end
        records.each_with_index do |record, index|
          unless record.is_a?(Hash)
            errors << "invalid_record: #{lang}[#{index}]"
            next
          end
          key = (record[:key] || record["key"]).to_s.strip
          url = (record[:url] || record["url"]).to_s.strip
          if url.empty?
            errors << "missing_url: #{lang}[#{index}]"
          elsif key.empty?
            unkeyed << { language: lang, url: url }
          else
            by_key[key][lang] << url
            by_url[lang][url] << key
          end
        end
      end
      conflicting = by_url.flat_map do |lang, urls|
        urls.filter_map { |url, keys| [lang, url] if keys.uniq.size > 1 }
      end
      # An event seen once without a key and elsewhere with a key is not
      # safely a candidate until the missing-key evidence is reconciled.
      unkeyed_urls = unkeyed.map { |row| [row[:language], row[:url]] }
      mixed = by_url.flat_map do |lang, urls|
        urls.keys.filter_map { |url| [lang, url] if unkeyed_urls.include?([lang, url]) }
      end
      conflicting_keys = (conflicting + mixed).flat_map { |lang, url| by_url.fetch(lang).fetch(url) }.uniq
      groups = by_key.keys.sort.map do |key|
        urls = by_key.fetch(key).transform_values { |values| values.uniq.sort }
        status = if conflicting_keys.include?(key)
          "conflicting_url"
        elsif urls.values.any? { |values| values.size > 1 }
          "ambiguous"
        elsif urls.values.any?(&:empty?)
          "unmatched"
        else
          "candidate_pair"
        end
        Group.new(key: key, status: status, urls: urls)
      end
      unkeyed.uniq!
      errors.concat(conflicting.map { |lang, url| "conflicting_keys_for_url: #{lang}:#{url}" })
      errors.concat(mixed.map { |lang, url| "mixed_keyed_and_unkeyed_url: #{lang}:#{url}" })
      overall = if errors.any?
        "invalid_inputs"
      elsif groups.all? { |group| group.status == "candidate_pair" } && unkeyed.empty?
        "all_candidates"
      else
        "requires_review"
      end
      Result.new(status: overall, groups: groups, unkeyed: unkeyed, errors: errors)
    end
  end
end
