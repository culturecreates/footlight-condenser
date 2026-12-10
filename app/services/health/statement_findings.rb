# frozen_string_literal: true

require "set"

module Health
  # Read-only views over the existing currency population. A Source timestamp
  # is a proxy, not proof of a DSL change. Statement status is independent of
  # failed-attempt provenance. No new hazard or lifecycle decision is made.
  class StatementFindings
    MAX_SOURCES = 10
    MAX_STATEMENTS = 3

    def self.call(rows:, evidence:)
      new(rows, evidence).call
    end

    def initialize(rows, evidence)
      @evidence = evidence
      @rows = StatementCurrency.automatic_rows(rows, website_id: evidence.website.id)
      @identity_by_page = {}
      @current_keys = evidence.current.keys.to_set - evidence.pending.keys.to_set
      @unresolved_only_keys = evidence.unresolved.keys.to_set - evidence.current.keys.to_set - evidence.pending.keys.to_set
      evidence.groups.each do |key, members|
        members.each { |page| @identity_by_page[page.id] = key }
      end
    end

    def affected_rows(kind)
      case kind.to_s
      when "source_update"
        @rows.select { |row| StatementCurrency.predates_source_update?(row) }
      when "problem_status"
        @rows.select { |row| row[6] == true && row[7] == "problem" }
      else
        raise ArgumentError, "Unknown Statement finding"
      end
    end

    def call
      { basis: "saved_statement_status_and_source_timestamps", complete_scope: @evidence.complete_sample?,
        source_update: describe(affected_rows("source_update")), problem_status: describe(affected_rows("problem_status")) }
    end

    private

    def describe(rows)
      groups = rows.group_by { |row| row[5] }
      summaries = groups.map do |source_id, members|
        { source_id: source_id, **counts(members) }
      end
      # Prefer known current exposure, then number of affected Statements.
      examples = summaries.sort_by { |group| [-group[:current_event_identities], -group[:statements], group[:source_id]] }.first(MAX_SOURCES)
      metadata = Source.joins(:property).where(id: examples.map { |group| group[:source_id] })
        .pluck(:id, "properties.label", :language).to_h { |id, label, language| [id, [label, language]] }
      examples.each do |group|
        label, language = metadata[group[:source_id]]
        members = groups.fetch(group[:source_id]).sort_by do |row|
          [@current_keys.include?(@identity_by_page[row[0]]) ? 0 : 1, row[8]]
        end
        group.merge!(property: label, source_language: language,
          statement_examples: members.first(MAX_STATEMENTS).map { |row| { statement_id: row[8], webpage_id: row[0] } })
      end
      { **counts(rows), sources: groups.size, source_examples: examples }
    end

    def counts(rows)
      pages = rows.map(&:first).uniq
      keys = pages.filter_map { |id| @identity_by_page[id] }.to_set
      { statements: rows.size, webpages: pages.size, current_event_identities: (keys & @current_keys).size,
        unresolved_only_event_identities: (keys & @unresolved_only_keys).size }
    end
  end
end
