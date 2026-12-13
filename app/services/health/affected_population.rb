# frozen_string_literal: true

module Health
  # Re-evaluate canonical saved evidence on demand. No full assessment,
  # diagnostic payload, network operation or refresh is needed.
  class AffectedPopulation
    PAGE_SIZE = 50
    FILTER_KEYS = %i[population population_field population_source_id population_page population_attempt population_webpage_id population_type].freeze
    LABELS = {
      "current_requirements" => "Current Event identities missing saved publication requirements",
      "unresolved_date_gaps" => "Unresolved-only identities needing Date evidence review",
      "no_usable_saved_dates" => "Identities without usable saved Dates",
      "ambiguous_or_unusable_date_evidence" => "Identities with ambiguous or unusable Date evidence",
      "saved_dates_without_confirmed_temporal_status" => "Identities with saved Dates but unresolved temporal status",
      "current_outside_horizon" => "Current identities with a webpage outside the archive horizon",
      "current_exclusively_outside_horizon" => "Current identities represented exclusively outside the archive horizon",
      "source_update" => "Selected non-manual Statements predating Source updates",
      "problem_status" => "Selected non-manual Statements with saved problem status",
      "missing_status" => "Selected Statements with saved missing status",
      "failed_with_reviewable_status" => "Selected Statements with OK/Updated status and recorded failed latest extraction",
      "critical_problem_status" => "Current required-field Statements with saved problem status",
      "other_problem_status" => "Other Statements with saved problem status",
      "critical_source_update" => "Current required-field Statements predating Source updates",
      "other_source_update" => "Other Statements predating Source updates",
      "critical_missing_status" => "Current required-field Statements with saved missing status",
      "other_missing_status" => "Other Statements with saved missing status",
      "critical_failed_with_reviewable_status" => "Current required-field Statements with OK/Updated status and recorded failed latest extraction",
      "other_failed_with_reviewable_status" => "Other Statements with OK/Updated status and recorded failed latest extraction",
      "failed_attempts" => "Selected non-manual Statements with recorded failed latest attempts",
      "discovery_expected" => "Eligible configured capture URLs",
      "discovery_acquired" => "Eligible configured capture URLs with acquired Event webpages",
      "discovery_missing" => "Eligible configured capture URLs without acquired Event webpages"
    }.freeze
    STATEMENT_KINDS = %w[source_update problem_status failed_attempts missing_status failed_with_reviewable_status critical_problem_status other_problem_status critical_source_update other_source_update critical_missing_status other_missing_status critical_failed_with_reviewable_status other_failed_with_reviewable_status].freeze
    URL_KINDS = %w[discovery_expected discovery_acquired discovery_missing].freeze
    ATTEMPT_KINDS = %w[primary_abort primary_ok other_or_unknown non_abort].freeze
    FIELDS = %w[Title Dates Location].freeze

    def self.valid_filters?(filters, webpage: nil)
      kind, field, source, page, attempt, page_id, type = filters.values_at(*FILTER_KEYS)
      LABELS.key?(kind) &&
        (field.nil? || (kind == "current_requirements" && FIELDS.include?(field))) &&
        (source.nil? || (STATEMENT_KINDS.include?(kind) && positive_id?(source))) &&
        (page.nil? || positive_id?(page)) &&
        (attempt.nil? || (kind == "failed_attempts" && ATTEMPT_KINDS.include?(attempt))) &&
        (page_id.nil? || (kind == "failed_attempts" && positive_id?(page_id))) &&
        (type.nil? || (kind == "failed_attempts" && %w[event resource_list].include?(type))) &&
        (!webpage || (!URL_KINDS.include?(kind) && type != "resource_list"))
    end

    def self.positive_id?(value)
      value.is_a?(String) && value.match?(/\A[1-9]\d{0,17}\z/)
    end
    private_class_method :positive_id?

    def self.call(website:, filters:, webpage: nil, limit: Evidence::MAX_PAGES, as_of: Time.current)
      raise ArgumentError, "Invalid population filters" unless valid_filters?(filters, webpage: webpage)

      new(Evidence.new(website: website, webpage: webpage, limit: limit, as_of: as_of), filters).call
    end

    def initialize(evidence, filters)
      @evidence = evidence
      @filters = filters.compact
      @kind = @filters.fetch(:population)
    end

    def call
      return discovery_population if URL_KINDS.include?(@kind)
      return attempt_population if @kind == "failed_attempts"

      statements = STATEMENT_KINDS.include?(@kind)
      members = statements ? statement_rows : identity_keys
      paginate(members, unit: statements ? "Statements" : "Event identities", inspected: @evidence.pages.size,
        scope: @evidence.total_pages, complete: @evidence.complete_sample?) do |visible|
        statements ? render_statements(visible) : visible.map { |key| identity_row(key) }
      end
    end

    # Use the same canonical membership as the technical drilldown, before
    # pagination. The review consumer must not reconstruct these predicates.
    def review_membership
      raise ArgumentError, 'This population has no acquired Event review scope' if URL_KINDS.include?(@kind) || @filters[:population_type] == 'resource_list'
      result = call
      statement_ids = if result[:unit] == 'Statements'
        @all_members.map { |row| row.is_a?(Hash) ? row.fetch(:statement_id) : row.fetch(8) }
      else
        []
      end
      if result[:unit] == 'Statements'
        page_ids = Statement.where(id: statement_ids, webpage_id: @evidence.pages.map(&:id)).distinct.pluck(:webpage_id)
        identities = @evidence.groups.select { |_, pages| pages.any? { |page| page_ids.include?(page.id) } }.keys
      else
        identities = @all_members
      end
      result.slice(:label, :unit, :total, :as_of, :complete_scope, :filters).merge(
        identities: identities, statement_ids: statement_ids, event_count: identities.size)
    end

    private

    def paginate(members, unit:, inspected:, scope:, complete:, **extra)
      @all_members = members
      total = members.size
      last_page = [(total + PAGE_SIZE - 1) / PAGE_SIZE, 1].max
      page = [@filters.fetch(:population_page, "1").to_i, last_page].min
      visible = members.slice((page - 1) * PAGE_SIZE, PAGE_SIZE) || []
      { label: LABELS.fetch(@kind), unit: unit, total: total, page: page, last_page: last_page,
        page_size: PAGE_SIZE, rows: yield(visible), filters: @filters.except(:population_page),
        inspected_webpages: inspected, scope_webpages: scope, complete_scope: complete,
        as_of: @evidence.as_of.iso8601(6), **extra }
    end

    def attempt_population
      if @filters[:population_type] == "resource_list"
        lists = AcquisitionObservation.resource_lists(@evidence.website)
        ids, scope = lists.order(:id).limit(Evidence::MAX_PAGES).pluck(:id), lists.count
      else
        ids, scope = @evidence.pages.map(&:id), @evidence.total_pages
      end
      rows = AcquisitionObservation.new(@evidence).failed_attempt_rows(ids)
      if (source = @filters[:population_source_id])
        rows = rows.select { |row| row[:source_id] == source.to_i }
      end
      if (page_id = @filters[:population_webpage_id])
        rows = rows.select { |row| row[:webpage_id] == page_id.to_i }
      end
      if (attempt = @filters[:population_attempt])
        rows = rows.select do |row|
          category = AttemptBreakdown.category(row[:primary_result])
          attempt == "non_abort" ? category != "primary_abort" : category == attempt
        end
      end
      paginate(rows.sort_by { |row| row[:statement_id] }, unit: "Statements", inspected: ids.size,
        scope: scope, complete: ids.size == scope, failed_attempts: true) do |visible|
        metadata = Source.joins(:property).where(id: visible.map { |row| row[:source_id] }.uniq)
          .pluck(:id, "properties.label", :language).to_h { |id, label, language| [id, [label, language]] }
        visible.map do |row|
          label, language = metadata[row[:source_id]]
          row.merge(property: label, language: language)
        end
      end
    end

    def discovery_population
      inventory = @evidence.inventory
      verified = inventory && inventory[:comparable] && inventory[:source_verified]
      expected = verified ? @evidence.expected_urls : []
      acquired = verified ? @evidence.acquired_expected_urls : []
      urls = case @kind
      when "discovery_expected" then expected
      when "discovery_acquired" then acquired
      else expected - acquired
      end
      report = paginate(urls.sort, unit: "source URLs", inspected: @evidence.pages.size,
        scope: @evidence.total_pages, complete: @evidence.acquisition_scope_complete?,
        discovery: true, verified: !!verified, capture: inventory&.slice(:kind, :run_id, :observed_at)) do |visible|
        pages = @evidence.website.webpages.event_pages.where(url: visible).order(:id).pluck(:url, :id).group_by(&:first)
        visible.map { |url| { url: url, webpage_ids: pages.fetch(url, []).map(&:last) } }
      end
      report[:total] = nil unless verified
      report
    end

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
