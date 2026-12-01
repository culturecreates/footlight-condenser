# frozen_string_literal: true

require "uri"

module ResourceLists
  # An operator-facing, read-only comparison of two explicitly supplied
  # language page inventories. A side-by-side row is NEVER import authority.
  #
  # Expected page tuples must be in source traversal order, independently for
  # each language. The caller must separately establish pagination completeness.
  class PairingComparison
    LANGUAGES = %w[en fr].freeze
    MODES = %w[natural observed keyed].freeze
    Result = Struct.new(:status, :mode, :rows, :counts, :errors,
      :missing_pages, :extra_pages, :unverified_pages, :empty_languages,
      :inventory_authoritative, :import_authorized, keyword_init: true)

    def self.for_audit(website:, audit:)
      mode = website.resource_list_pairing_mode
      if mode == "auto"
        keys = LANGUAGES.map do |language|
          audit.sources.select { |source| source[:language] == language && source[:keyed] }
            .flat_map { |source| source.fetch(:cards, []).map { |card| card[:key].presence } }.compact
        end
        supplied = audit.sources.any? { |source| source[:pairing_keys_supplied] }
        mode = supplied || (keys.first & keys.last).any? ? "keyed" : "natural"
      end
      audit.respond_to?(mode) ? audit.public_send(mode) : audit.keyed
    end

    # The URI shortcut mints URL-derived identities; custom URI DSL supplies
    # correspondence keys, even when none currently match the other language.
    def self.supplied_keys?(source)
      return false unless source
      steps = Dsl::LibraryExpander.call(source.algorithm_value.to_s).fetch(:steps)
      steps.none? { |step| step.partition("=").first == "uri" }
    end

    def self.call(pages:, expected_pages:, mode:, metadata_by_url: {}, allow_single_language: false)
      new(pages: pages, expected_pages: expected_pages, mode: mode,
        metadata_by_url: metadata_by_url, allow_single_language: allow_single_language).call
    end

    def initialize(pages:, expected_pages:, mode:, metadata_by_url:, allow_single_language: false)
      @pages, @expected_pages, @mode = pages, expected_pages, mode.to_s
      @metadata_by_url = metadata_by_url
      @allow_single_language = allow_single_language
    end

    def call
      validate_arguments!
      missing = @expected_pages - @pages.keys
      extra = @pages.keys - @expected_pages
      unverified = []
      errors = []
      records = LANGUAGES.to_h { |language| [language, []] }

      @expected_pages.each do |tuple|
        page = @pages[tuple]
        next unless page

        unless page.is_a?(Hash) && page[:status] == "observed" &&
            page[:problems].is_a?(Array) && page[:problems].empty? &&
            page[:cards].is_a?(Array)
          unverified << tuple
          next
        end

        language, number = tuple
        page[:cards].each_with_index do |card, index|
          unless card.is_a?(Hash)
            errors << "invalid_card: #{language}[#{number}][#{index}]"
            next
          end
          url = (card[:url] || card["url"]).to_s.strip
          unless valid_url?(url)
            errors << "invalid_url: #{language}[#{number}][#{index}]"
            next
          end
          key = (card[:key] || card["key"]).to_s.strip
          records.fetch(language) << {
            language: language, key: key, url: url,
            page: number, position: index + 1,
            original_position: card[:original_position] || card["original_position"] || index + 1,
            metadata: metadata_for(url)
          }
        end
      end

      records.transform_values! { |items| entries_for(items, items.map { |item| item[:url] }.uniq) } if @mode == "natural"
      empty_languages = LANGUAGES.select { |language| records.fetch(language).empty? }
      valid_capture = missing.empty? && extra.empty? && unverified.empty? &&
        empty_languages.empty? && errors.empty?

      rows = @mode == "keyed" ? keyed_rows(records, errors) : natural_rows(records)
      rows.each { |row| row[:single_language] = true } if @allow_single_language && @expected_pages.map(&:first).uniq.one?
      status = if errors.any?
        "invalid_records"
      elsif !valid_capture
        "unverified_inventory"
      else
        "comparison_ready"
      end

      Result.new(status: status, mode: @mode, rows: rows,
        counts: LANGUAGES.to_h { |lang| [lang, records.fetch(lang).size] },
        errors: errors.uniq, missing_pages: missing, extra_pages: extra,
        unverified_pages: unverified, empty_languages: empty_languages,
        inventory_authoritative: false, import_authorized: false)
    end

    private

    def validate_arguments!
      raise ArgumentError, "pages must be a Hash" unless @pages.is_a?(Hash)
      raise ArgumentError, "metadata_by_url must be a Hash" unless @metadata_by_url.is_a?(Hash)
      raise ArgumentError, "Unsupported mode" unless MODES.include?(@mode)
      unless @expected_pages.is_a?(Array) && @expected_pages.any? &&
          @expected_pages.uniq.size == @expected_pages.size &&
          @expected_pages.all? { |tuple| tuple.is_a?(Array) && tuple.size == 2 &&
            LANGUAGES.include?(tuple.first) && (tuple.last.is_a?(String) || tuple.last.is_a?(Integer)) } &&
          (@allow_single_language || @expected_pages.map(&:first).uniq.sort == LANGUAGES)
        raise ArgumentError, "Expected ordered, unique EN/FR page tuples"
      end
    end

    def valid_url?(url)
      uri = URI.parse(url)
      %w[http https].include?(uri.scheme) && uri.host && uri.userinfo.nil? &&
        uri.fragment.nil? && uri.to_s == url
    rescue URI::InvalidURIError
      false
    end

    def metadata_for(url)
      value = @metadata_by_url[url]
      raise ArgumentError, "Invalid metadata for #{url}" if value && !value.is_a?(Hash)

      { title: value && (value[:title] || value["title"]),
        rdf_uri: value && (value[:rdf_uri] || value["rdf_uri"]),
        event_webpage_id: value && (value[:event_webpage_id] || value["event_webpage_id"]),
        date_values: value && (value[:date_values] || value["date_values"]),
        date_sort: value && (value[:date_sort] || value["date_sort"]),
        date_display: value && (value[:date_display] || value["date_display"]),
        date_count: value && (value[:date_count] || value["date_count"]),
        date_provenance: value && (value[:date_provenance] || value["date_provenance"]),
        date_statement_id: value && (value[:date_statement_id] || value["date_statement_id"]),
        date_webpage_id: value && (value[:date_webpage_id] || value["date_webpage_id"]),
        date_statement_page_url: value && (value[:date_statement_page_url] || value["date_statement_page_url"]),
        date_source_id: value && (value[:date_source_id] || value["date_source_id"]),
        date_refreshed_at: value && (value[:date_refreshed_at] || value["date_refreshed_at"]),
        date_conflict: value && (value[:date_conflict] || value["date_conflict"]) }
    end

    def natural_rows(records)
      length = records.values.map(&:length).max.to_i
      Array.new(length) do |index|
        { index: index + 1, key: nil, status: @mode == "natural" ? (records["en"][index] && records["fr"][index] ? "candidate_pair" : "unmatched") : "visual_only",
          en: records["en"][index] ? [records["en"][index]] : [],
          fr: records["fr"][index] ? [records["fr"][index]] : [] }
      end
    end

    def keyed_rows(records, errors)
      streams = LANGUAGES.to_h do |language|
        [language, records.fetch(language).map { |row| { key: row[:key], url: row[:url] } }]
      end
      review = KeyedCalendarReview.call(streams: streams)
      errors.concat(review.errors)
      rows = review.groups.map.with_index do |group, index|
        { index: index + 1, key: group.key, status: group.status,
          en: entries_for(records["en"], group.urls.fetch("en")),
          fr: entries_for(records["fr"], group.urls.fetch("fr")) }
      end
      # Unkeyed URLs are visible but never paired by order or elimination.
      review.unkeyed.each do |item|
        language = item.fetch(:language)
        rows << { index: rows.length + 1, key: nil, status: "unkeyed",
          en: language == "en" ? entries_for(records["en"], [item.fetch(:url)]) : [],
          fr: language == "fr" ? entries_for(records["fr"], [item.fetch(:url)]) : [] }
      end
      rows
    end

    def entries_for(records, urls)
      urls.filter_map do |url|
        sightings = records.select { |record| record[:url] == url }
        next if sightings.empty?

        sightings.first.merge(
          occurrences: sightings.map { |record| { page: record[:page], position: record[:position] } }
        )
      end
    end
  end
end
