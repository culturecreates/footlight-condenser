# frozen_string_literal: true

require "csv"

module ResourceLists
  # Read-only, bounded presentation of a completed pairing comparison.
  # Filtering or paging NEVER changes the underlying inventory or pair evidence.
  class PairingAuditTable
    PAGE_SIZE = 50
    FILTERS = %w[all needs_review missing ambiguous identity_conflicts].freeze
    CSV_HEADER = %w[status review_flags key en_url en_title en_rdf_uri en_source_page en_position fr_url fr_title fr_rdf_uri fr_source_page fr_position].freeze

    Result = Struct.new(:rows, :filtered_rows, :page, :total_pages, :total_rows, :filtered_count,
      :filter, :query, :issue_counts, keyword_init: true) do
      def csv
        CSV.generate(force_quotes: true) do |out|
          out << CSV_HEADER
          filtered_rows.each do |row|
            en = row[:en].first || {}
            fr = row[:fr].first || {}
            out << [row[:status], row[:review_flags].join("|"), row[:key],
              en[:url], en.dig(:metadata, :title), en.dig(:metadata, :rdf_uri), en[:page], en[:position],
              fr[:url], fr.dig(:metadata, :title), fr.dig(:metadata, :rdf_uri), fr[:page], fr[:position]
            ].map { |cell| PairingAuditTable.safe_csv_cell(cell) }
          end
        end
      end
    end

    def self.call(comparison:, query: nil, filter: nil, page: nil)
      new(comparison: comparison, query: query, filter: filter, page: page).call
    end

    def self.safe_csv_cell(value)
      text = value.to_s
      # Avoid spreadsheet formula interpretation for imported event titles/keys.
      text.match?(/\A\s*[=+@-]/) ? "'#{text}" : text
    end

    def initialize(comparison:, query:, filter:, page:)
      @comparison = comparison
      @query = query.to_s.strip[0, 160]
      @filter = FILTERS.include?(filter.to_s) ? filter.to_s : "all"
      @requested_page = Integer(page, exception: false).to_i
      @requested_page = 1 if @requested_page < 1
    end

    def call
      raise ArgumentError, "Comparison is required" unless @comparison&.rows.is_a?(Array)

      annotated = @comparison.rows.map do |row|
        row.merge(status: (row[:excluded_from_import] ? "confirmed_past" : row[:status]), review_flags: flags_for(row),
          position_comparable: position_comparable?(row),
          position_difference: position_difference?(row))
      end
      issue_counts = {
        "needs_review" => annotated.count { |row| row[:review_flags].any? },
        "missing" => annotated.count { |row| row[:review_flags].include?("missing_counterpart") },
        "ambiguous" => annotated.count { |row| row[:review_flags].include?("ambiguous_or_unkeyed") },
        "identity_conflicts" => annotated.count { |row| row[:review_flags].any? { |flag| flag.include?("identity") } },
        "positions_compared" => annotated.count { |row| row[:position_comparable] },
        "position_differences" => annotated.count { |row| row[:position_difference] }
      }
      filtered = annotated.select { |row| matches_filter?(row) && matches_query?(row) }
      pages = [(filtered.size.to_f / PAGE_SIZE).ceil, 1].max
      current = [@requested_page, pages].min

      Result.new(rows: filtered.slice((current - 1) * PAGE_SIZE, PAGE_SIZE) || [],
        filtered_rows: filtered, page: current, total_pages: pages,
        total_rows: annotated.size, filtered_count: filtered.size,
        filter: @filter, query: @query, issue_counts: issue_counts)
    end

    private

    def flags_for(row)
      return [] if @comparison.mode.to_s == "observed" || row[:status] == "visual_only" || row[:excluded_from_import]

      flags = Array(row[:review_issues]) + Array(row[:import_issues])
      flags << "excluded_by_review" if row[:review_action] == "unpair"
      flags << "ordering_disruption" if @comparison.mode.to_s == "natural" && @comparison.counts.values.uniq.size > 1 && !row[:single_language] && row[:review_action] != "pair"
      en, fr = row.fetch(:en), row.fetch(:fr)
      flags << "missing_counterpart" if (en.empty? || fr.empty?) && !row[:single_language]
      flags << "ambiguous_or_unkeyed" if row[:status].to_s.match?(/ambiguous|unkeyed|collision|duplicate/)
      flags << "key_or_stored_identity_conflict" if row[:status].to_s.match?(/conflict|disagrees/)
      if en.one? && fr.one?
        en_dates, fr_dates = [en, fr].map { |items| items.first.dig(:metadata, :date_values) }
        if [en, fr].any? { |items| items.first.dig(:metadata, :date_provenance) == "direct" && items.first.dig(:metadata, :date_values).blank? }
          flags << "independent_dates_missing"
        end
        flags << "divergent_dates" if en_dates.present? && fr_dates.present? && en_dates != fr_dates
        flags << "divergent_dates" if [en, fr].any? { |items| items.first.dig(:metadata, :date_conflict) }
        en_uri = en.first.dig(:metadata, :rdf_uri).presence
        fr_uri = fr.first.dig(:metadata, :rdf_uri).presence
        if en_uri && fr_uri && ReviewedImportManifest.identity(en_uri) != ReviewedImportManifest.identity(fr_uri)
          flags << "existing_identity_conflict"
        elsif en_uri.present? != fr_uri.present?
          flags << "one_existing_identity"
        end
      end
      if @comparison.mode.to_s == "natural" && en.one? && fr.one? && row[:review_action] != "pair"
        dates = en.first.dig(:metadata, :date_values)
        duplicates = @comparison.rows.count { |other| other[:en].one? && other[:en].first.dig(:metadata, :date_values) == dates }
        flags << "ambiguous_dates" if dates.present? && duplicates > 1 &&
          !(en.first.dig(:metadata, :rdf_uri).present? && ReviewedImportManifest.identity(en.first.dig(:metadata, :rdf_uri)) == ReviewedImportManifest.identity(fr.first.dig(:metadata, :rdf_uri)))
      end
      flags.uniq
    end

    def position_comparable?(row)
      return false unless %w[natural observed].include?(@comparison.mode.to_s)
      return false unless row.fetch(:en).one? && row.fetch(:fr).one?

      row.fetch(:en).first.dig(:metadata, :rdf_uri).present? &&
        row.fetch(:fr).first.dig(:metadata, :rdf_uri).present?
    end

    def position_difference?(row)
      position_comparable?(row) &&
        ReviewedImportManifest.identity(row.fetch(:en).first.dig(:metadata, :rdf_uri)) != ReviewedImportManifest.identity(row.fetch(:fr).first.dig(:metadata, :rdf_uri))
    end

    def matches_filter?(row)
      case @filter
      when "needs_review" then row[:review_flags].any?
      when "missing" then row[:review_flags].include?("missing_counterpart")
      when "ambiguous" then row[:review_flags].include?("ambiguous_or_unkeyed")
      when "identity_conflicts" then row[:review_flags].any? { |flag| flag.include?("identity") }
      else true
      end
    end

    def matches_query?(row)
      return true if @query.empty?

      content = [row[:key], row[:status], *%i[en fr].flat_map do |language|
        row.fetch(language).flat_map do |item|
          [item[:url], item[:page], item.dig(:metadata, :title), item.dig(:metadata, :rdf_uri)]
        end
      end].compact.join(" ").downcase
      content.include?(@query.downcase)
    end
  end
end
