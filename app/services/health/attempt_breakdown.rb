# frozen_string_literal: true

module Health
  # Only recorded latest failures. An OK primary document may be cached;
  # downstream failures include dependencies, absent values and save errors.
  # Grouping is a diagnostic lead, not a reconstruction of HTTP requests.
  class AttemptBreakdown
    MAX_EXAMPLES = 10

    def self.call(rows:, evidence:)
      new(rows, evidence).call
    end

    def initialize(rows, evidence)
      @rows = rows
      @current_identity_by_page = {}
      evidence.current.each do |key, members|
        next if evidence.pending.key?(key)

        members.each { |page| @current_identity_by_page[page.id] = key }
      end
    end

    def call
      groups = @rows.group_by { |row| category(row[:primary_result]) }
      aborts = groups.fetch("primary_abort", [])
      after_ok = groups.fetch("primary_ok", [])
      unknown = groups.fetch("other_or_unknown", [])
      by_page = aborts.group_by { |row| row[:webpage_id] }
      by_source = (after_ok + unknown).group_by { |row| row[:source_id] }
      ranked_pages = ranked(by_page)
      ranked_sources = ranked(by_source)
      metadata = Source.joins(:property).where(id: ranked_sources.map(&:first))
        .pluck(:id, "properties.label", :language).to_h { |id, label, language| [id, [label, language]] }

      { basis: "recorded_latest_statement_attempts",
        primary_abort: counts(aborts), primary_ok: counts(after_ok), other_or_unknown: counts(unknown),
        abort_webpage_groups: by_page.size, other_source_groups: by_source.size,
        abort_webpage_examples: ranked_pages.map { |id, rows| { webpage_id: id, **counts(rows) } },
        other_source_examples: ranked_sources.map do |id, rows|
          label, language = metadata[id]
          { source_id: id, property: label, source_language: language, **counts(rows),
            primary_ok_statements: rows.count { |row| category(row[:primary_result]) == "primary_ok" } }
        end }
    end

    def self.category(result)
      case result
      when "abort" then "primary_abort"
      when "ok" then "primary_ok"
      else "other_or_unknown"
      end
    end

    private

    def category(result) = self.class.category(result)

    def counts(rows)
      page_ids = rows.map { |row| row[:webpage_id] }.uniq
      { statements: rows.size, webpages: page_ids.size, sources: rows.map { |row| row[:source_id] }.uniq.size,
        current_event_identities: page_ids.filter_map { |id| @current_identity_by_page[id] }.uniq.size,
        with_saved_primary: rows.count { |row| row[:saved_primary] },
        with_problem_status: rows.count { |row| row[:problem_status] } }
    end

    def ranked(groups)
      groups.sort_by { |id, rows| [-rows.size, id] }.first(MAX_EXAMPLES)
    end
  end
end
