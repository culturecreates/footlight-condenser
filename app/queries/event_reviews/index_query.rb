# frozen_string_literal: true

require 'will_paginate/collection'

module EventReviews
  class IndexQuery
    SORTS = %w[attention title].freeze
    COHORTS = %w[active current unresolved historical all].freeze
    REVIEW_FILTERS = %w[all missing changed failed ambiguous evidence_unavailable].freeze
    attr_reader :properties, :scope, :total_events, :total_pages, :inspected_pages, :property, :rows, :patterns, :health_membership, :signal_totals

    def initialize(website:, property_id: nil, cohort: nil, term: '', sort: 'attention', direction: 'asc', page: 1, per_page: 25, odd_only: nil,
      population_filters: {}, health_webpage: nil, review_filter: 'all', review_state: 'all', as_of: Time.current)
      @website, @term = website, term.to_s.strip.downcase
      @sort = SORTS.include?(sort) ? sort : 'attention'
      @direction = %w[asc desc].include?(direction) ? direction : 'asc'
      @cohort = COHORTS.include?(cohort) ? cohort : population_filters.present? ? 'all' : 'active'
      @page, @per_page = [page.to_i, 1].max, per_page.to_i.clamp(10, 50)
      @property_id = property_id.to_s
      @odd_only = odd_only == '1'
      @population_filters, @health_webpage = population_filters, health_webpage
      @review_filter = REVIEW_FILTERS.include?(review_filter) ? review_filter : 'all'
      @review_state = %w[all needs_assessment current_assessment stale_assessment recorded_findings].include?(review_state) ? review_state : 'all'
      @as_of = as_of
    end

    def call
      evidence = Health::Evidence.new(website: @website, webpage: @health_webpage, as_of: @as_of)
      if @population_filters.present?
        raise ArgumentError, 'Invalid Health population' unless Health::AffectedPopulation.valid_filters?(@population_filters, webpage: @health_webpage)
        @health_membership = Health::AffectedPopulation.new(evidence, @population_filters).review_membership
      end
      @total_pages, @inspected_pages = evidence.total_pages, evidence.pages.size
      applicable = Statements::RefreshWebpageStatementsService.property_ids_for_class_name('Event', [])
      @properties = Property.joins(:sources).where(id: applicable, sources: { website_id: @website.id }).distinct.order(:id).to_a
      @property = @properties.find { |item| item.id.to_s == @property_id }
      raise ArgumentError, 'Property is outside this Website' if @property_id.present? && !@property
      if @property_id.blank? && (source_id = @population_filters[:population_source_id])
        source = @website.sources.find_by(id: source_id)
        @property = @properties.find { |item| item.id == source&.property_id }
      end
      @scope = @cohort
      groups = case @cohort
      when 'current' then evidence.current_resolved
      when 'unresolved' then evidence.groups.slice(*evidence.temporal_reason_groups.values.flatten)
      when 'historical' then evidence.historical
      when 'all' then evidence.groups
      else evidence.groups.except(*evidence.historical.keys)
      end
      groups = groups.slice(*health_membership[:identities]) if health_membership
      selected = Statement.where(webpage_id: evidence.pages.map(&:id), selected_individual: true,
        source_id: @website.sources.select(:id)).includes(:webpage, source: :property)
      effective = Statements::EffectiveSelection.apply(selected).includes(:webpage, source: :property).group_by(&:webpage_id)
      origin_by_page = health_membership ? Statement.where(id: health_membership[:statement_ids]).pluck(:webpage_id, :id).group_by(&:first) : {}
      signals = Signals.new(evidence)
      list = groups.map do |identity, pages|
        fields = pages.flat_map { |member| effective.fetch(member.id, []) }.group_by { |row| row.source.property.label }
        title = Array(fields['Title']).sort_by { |row| [row.source.language == @website.default_language ? 0 : 1, row.id] }.first&.cache.presence || identity
        targets = @property ? fields.values.flatten.select { |row| row.source.property_id == @property.id } : fields.values.flatten
        conflicts = targets.group_by { |row| [row.source.property_id, row.source.language] }.count { |_, owners| owners.size > 1 }
        operational = signals.operational(pages, property: @property)
        operational << { kind: 'identity_pending' } if pages.any?(&:resource_list_identity_pending?)
        operational << { kind: 'selected_ownership_conflict' } if conflicts.positive?
        { identity: identity, title: title, pages: pages, fields: fields, targets: targets,
          health_statement_ids: pages.flat_map { |member| origin_by_page.fetch(member.id, []).map(&:last) },
          pending: pages.any?(&:resource_list_identity_pending?), operational: operational,
          changes: targets.select { |row| row.status.in?(%w[initial updated]) },
          cohort: evidence.current_resolved.key?(identity) ? 'Current' : evidence.historical.key?(identity) ? 'Confirmed history' : 'Time unresolved' }
      end
      latest = EventReviewAssessment.where(statement_id: list.flat_map { |row| row[:targets].map(&:id) }, website_id: @website.id)
        .select('DISTINCT ON (statement_id) id, statement_id, evidence_version, verdict').order(:statement_id, id: :desc).index_by(&:statement_id)
      expected_ids = list.flat_map { |row| row[:targets] }.select do |target|
        previous = latest[target.id]
        previous&.verdict == 'expected_absence' && previous.evidence_version == Evidence.new(target, website: @website).version
      end.map(&:id)
      @patterns = Patterns.call(list.flat_map { |row| row[:targets] }, required: signals.method(:required?),
        available: ->(row) { signals.capture_available?(row.webpage) },
        expected_absence: ->(row) { expected_ids.include?(row.id) || signals.expected_alternative_absence?(row) })

      list.each do |row|
        row[:human_findings] = row[:targets].filter_map do |target|
          previous = latest[target.id]
          previous if previous && !(EventReviewAssessment::POSITIVE + ['expected_absence']).include?(previous.verdict)
        end
        row[:oddities] = row[:targets].flat_map { |target| patterns[:findings].fetch(target.id, []).map { |reason| [target, reason] } }
        row[:priority] = row[:operational].any? ? 0 : row[:human_findings].any? ? 1 : row[:changes].any? ? 2 : row[:oddities].any? ? 3 : 4
      end
      @signal_totals = { operational_events: list.count { |row| row[:operational].any? }, changed_events: list.count { |row| row[:changes].any? },
        anomalous_events: list.count { |row| row[:oddities].any? }, human_finding_events: list.count { |row| row[:human_findings].any? },
        source_observations: patterns[:observations].size }
      list.select! { |row| review_match?(row, evidence) }
      if @review_state != 'all'
        list.select! do |row|
          row[:targets].any? do |target|
            previous = latest[target.id]
            next row[:human_findings].any? { |finding| finding.statement_id == target.id } if @review_state == 'recorded_findings'
            next true if @review_state == 'needs_assessment' && previous&.verdict == 'inconclusive'
            current = previous && previous.evidence_version == Evidence.new(target, website: @website).version
            @review_state == 'current_assessment' ? current : @review_state == 'stale_assessment' ? previous && !current : !current
          end || (@review_state == 'needs_assessment' && row[:targets].empty?)
        end
      end
      list.select! { |row| row[:oddities].any? } if @odd_only
      list.select! { |row| [row[:identity], row[:title], row[:targets].map(&:cache).join(' ')].join(' ').downcase.include?(@term) } if @term.present?
      list.sort_by! { |row| @sort == 'title' ? [row[:title].downcase, row[:identity]] : [row[:priority], -row[:operational].size, -row[:human_findings].size, -row[:changes].size, -row[:oddities].size, row[:title].downcase, row[:identity]] }
      list.reverse! if @direction == 'desc'
      @total_events = list.size
      @rows = WillPaginate::Collection.create(@page, @per_page, list.size) { |pager| pager.replace(list.slice((@page - 1) * @per_page, @per_page) || []) }
      self
    end

    private

    def review_match?(row, evidence)
      case @review_filter
      when 'missing' then row[:targets].empty? || row[:targets].any? { |target| target.status == 'missing' }
      when 'changed' then row[:targets].any? { |target| target.status.in?(%w[initial updated]) }
      when 'ambiguous' then row[:pending] || row[:targets].group_by { |target| [target.source.property_id, target.source.language] }.any? { |_, owners| owners.size > 1 }
      when 'failed'
        @failed_pages ||= begin
          attempts = Health::AcquisitionObservation.new(evidence).failed_attempt_rows(evidence.pages.map(&:id))
          if @property
            source_ids = @website.sources.where(property_id: @property.id).pluck(:id)
            attempts.select! { |attempt| source_ids.include?(attempt[:source_id]) }
          end
          attempts.map { |item| item[:webpage_id] }.uniq
        end
        row[:pages].any? { |member| @failed_pages.include?(member.id) }
      when 'evidence_unavailable'
        row[:pages].any? do |page|
          doc = Distillator::CachedDocumentResolver.call(website: @website, url: page.url, wringer: nil, local_only: true)
          !doc || doc.content.blank?
        rescue Distillator::CachedDocumentResolver::Unavailable
          true
        end
      else true
      end
    end
  end
end
