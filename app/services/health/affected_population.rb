# frozen_string_literal: true

module Health
  # Re-evaluate canonical saved evidence on demand. No full assessment,
  # diagnostic payload, network operation or refresh is needed.
  class AffectedPopulation
    PAGE_SIZE = 50
    FILTER_KEYS = %i[population population_field population_source_id population_page].freeze
    LABELS = {
      "current_requirements" => "Current Event identities missing saved publication requirements",
      "unresolved_date_gaps" => "Unresolved-only identities needing Date evidence review",
      "no_usable_saved_dates" => "Identities without usable saved Dates",
      "ambiguous_or_unusable_date_evidence" => "Identities with ambiguous or unusable Date evidence",
      "saved_dates_without_confirmed_temporal_status" => "Identities with saved Dates but unresolved temporal status",
      "current_outside_horizon" => "Current identities with a webpage outside the archive horizon",
      "current_exclusively_outside_horizon" => "Current identities represented exclusively outside the archive horizon",
      "source_update" => "Selected non-manual Statements predating Source updates",
      "problem_status" => "Selected non-manual Statements with saved problem status"
    }.freeze
    STATEMENT_KINDS = %w[source_update problem_status].freeze
    FIELDS = %w[Title Dates Location].freeze

    def self.valid_filters?(filters)
      kind, field, source, page = filters.values_at(:population, :population_field, :population_source_id, :population_page)
      LABELS.key?(kind) &&
        (field.nil? || (kind == "current_requirements" && FIELDS.include?(field))) &&
        (source.nil? || (STATEMENT_KINDS.include?(kind) && positive_id?(source))) &&
        (page.nil? || positive_id?(page))
    end

    def self.positive_id?(value)
      value.is_a?(String) && value.match?(/\A[1-9]\d{0,17}\z/)
    end
    private_class_method :positive_id?

    def self.call(website:, filters:, webpage: nil, limit: Evidence::MAX_PAGES, as_of: Time.current)
      raise ArgumentError, "Invalid population filters" unless valid_filters?(filters)

      new(Evidence.new(website: website, webpage: webpage, limit: limit, as_of: as_of), filters).call
    end

    def initialize(evidence, filters)
      @evidence = evidence
      @filters = filters.compact
      @kind = @filters.fetch(:population)
    end

    def call
      statements = STATEMENT_KINDS.include?(@kind)
      members = statements ? statement_rows : identity_keys
      total = members.size
      last_page = [(total + PAGE_SIZE - 1) / PAGE_SIZE, 1].max
      page = [@filters.fetch(:population_page, "1").to_i, last_page].min
      visible = members.slice((page - 1) * PAGE_SIZE, PAGE_SIZE) || []
      rows = statements ? render_statements(visible) : visible.map { |key| identity_row(key) }
      { label: LABELS.fetch(@kind), unit: statements ? "Statements" : "Event identities", total: total,
        page: page, last_page: last_page, page_size: PAGE_SIZE, rows: rows, filters: @filters.except(:population_page),
        inspected_webpages: @evidence.pages.size, scope_webpages: @evidence.total_pages,
        complete_scope: @evidence.complete_sample?, as_of: @evidence.as_of.iso8601(6) }
    end

    private

    def identity_keys
      keys = case @kind
      when "current_requirements"
        field = @filters[:population_field]
        @evidence.current_requirements.select do |_key, issues|
          field ? issues.any? { |issue| issue[:field] == field } : issues.any?
        end.keys
      when "unresolved_date_gaps"
        @evidence.temporal_reason_groups.slice(*DateEvidenceFindings::DATE_GAP_REASONS).values.flatten - @evidence.current.keys
      when "current_outside_horizon", "current_exclusively_outside_horizon"
        @evidence.current_resolved.select do |_key, members|
          outside = members.count { |page| page.archive_date && page.archive_date <= @evidence.as_of }
          @kind == "current_outside_horizon" ? outside.positive? : outside == members.size
        end.keys
      else
        @evidence.temporal_reason_groups.fetch(@kind, [])
      end
      keys.sort_by { |key| @evidence.groups.fetch(key).map(&:id).min }
    end

    def identity_row(key)
      members = @evidence.groups.fetch(key)
      { identity: key, cohort: @evidence.current.key?(key) ? "Current" : "Unresolved only",
        missing_fields: @evidence.current_requirements.fetch(key, []).map { |issue| issue[:field] }.uniq,
        webpages: members.sort_by(&:id).map { |page| { id: page.id, language: page.language,
          outside_horizon: !!(page.archive_date && page.archive_date <= @evidence.as_of) } } }
    end

    def statement_rows
      rows = StatementFindings.new(StatementCurrency.rows(@evidence.pages.map(&:id)), @evidence).affected_rows(@kind)
      if (source = @filters[:population_source_id])
        rows = rows.select { |row| row[5] == source.to_i }
      end
      rows.sort_by { |row| row[8] }
    end

    def render_statements(rows)
      metadata = Source.joins(:property).where(id: rows.map { |row| row[5] }.uniq)
        .pluck(:id, "properties.label", :language).to_h { |id, label, language| [id, [label, language]] }
      rows.map do |page_id, _manual, _owner, stamp, updated, source_id, _selected, status, id|
        label, language = metadata[source_id]
        { statement_id: id, webpage_id: page_id, source_id: source_id, property: label,
          language: language, status: status, extracted_at: stamp&.iso8601(6), source_updated_at: updated&.iso8601(6) }
      end
    end
  end
end
