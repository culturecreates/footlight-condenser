# frozen_string_literal: true

require "set"

module Health
  # Read-only views over the existing currency population. A Source timestamp
  # is a proxy, not proof of a DSL change. Statement status is independent of
  # failed-attempt provenance. No new hazard or lifecycle decision is made.
  class StatementFindings
    MAX_SOURCES = 10
    MAX_STATEMENTS = 3
    REQUIRED_FIELDS = %w[Title Dates Location VirtualLocation].freeze
    KINDS = %w[source_update problem_status missing_status failed_with_reviewable_status].freeze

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
      kind = kind.to_s
      if kind.start_with?("critical_", "other_")
        category, base = kind.split("_", 2)
        return affected_rows(base).select { |row| critical_current?(row) == (category == "critical") }
      end
      case kind
      when "source_update"
        @rows.select { |row| StatementCurrency.predates_source_update?(row) }
      when "problem_status"
        @rows.select { |row| row[6] == true && row[7] == "problem" }
      when "missing_status"
        @rows.select { |row| row[7] == "missing" && !optional_location_missing?(row) }
      when "failed_with_reviewable_status"
        @rows.select { |row| %w[ok updated].include?(row[7]) && failed_ids.include?(row[8]) }
      else
        raise ArgumentError, "Unknown Statement finding"
      end
    end

    def call
      report = { basis: "saved_statement_status_source_timestamps_and_attempt_receipts", complete_scope: @evidence.complete_sample? }
      KINDS.each do |kind|
        rows = affected_rows(kind)
        critical, other = rows.partition { |row| critical_current?(row) }
        report[kind.to_sym] = describe(rows)
        report["critical_#{kind}".to_sym] = describe(critical)
        report["other_#{kind}".to_sym] = describe(other)
      end
      report
    end

    private

    # A required-field Source on a current identity is exposure, not proof
    # that a usable value is absent. Reuse the actual identity requirements.
    def critical_current?(row)
      @current_keys.include?(@identity_by_page[row[0]]) && REQUIRED_FIELDS.include?(source_metadata[row[5]]&.first)
    end

    def missing_same_requirement?(row)
      key = @identity_by_page[row[0]]
      return false unless @current_keys.include?(key)

      field = source_metadata[row[5]]&.first
      field = "Location" if field == "VirtualLocation"
      @evidence.current_requirements.fetch(key, []).any? { |issue| issue[:field] == field }
    end

    # A missing physical/virtual alternative is expected when the other
    # satisfies the location requirement. Do not promote optional absence.
    def optional_location_missing?(row)
      @current_keys.include?(@identity_by_page[row[0]]) &&
        %w[Location VirtualLocation].include?(source_metadata[row[5]]&.first) && !missing_same_requirement?(row)
    end

    def failed_ids
      @failed_ids ||= AcquisitionObservation.new(@evidence).failed_attempt_rows(@evidence.pages.map(&:id))
        .map { |row| row[:statement_id] }.to_set
    end

    def source_metadata
      @source_metadata ||= Source.joins(:property).where(id: @rows.map { |row| row[5] }.uniq)
        .pluck(:id, "properties.label", :language).to_h { |id, label, language| [id, [label, language]] }
    end

    def describe(rows)
      groups = rows.group_by { |row| row[5] }
      summaries = groups.map do |source_id, members|
        { source_id: source_id, **counts(members) }
      end
      # Prefer known current exposure, then number of affected Statements.
      examples = summaries.sort_by { |group| [-group[:current_event_identities], -group[:statements], group[:source_id]] }.first(MAX_SOURCES)
      metadata = source_metadata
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
        unresolved_only_event_identities: (keys & @unresolved_only_keys).size,
        current_identities_missing_same_requirement: rows.select { |row| missing_same_requirement?(row) }
          .map { |row| @identity_by_page[row[0]] }.uniq.size }
    end
  end
end
