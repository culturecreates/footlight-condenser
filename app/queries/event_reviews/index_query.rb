# frozen_string_literal: true

require 'will_paginate/collection'

module EventReviews
  class IndexQuery
    SORTS = %w[attention title].freeze
    COHORTS = %w[active current unresolved historical all].freeze
    attr_reader :properties, :scope, :total_events, :total_pages, :inspected_pages, :property, :rows, :patterns

    def initialize(website:, property_id: nil, cohort: 'active', term: '', sort: 'attention', direction: 'asc', page: 1, per_page: 25, odd_only: nil)
      @website, @term = website, term.to_s.strip.downcase
      @sort = SORTS.include?(sort) ? sort : 'attention'
      @direction = %w[asc desc].include?(direction) ? direction : 'asc'
      @cohort = COHORTS.include?(cohort) ? cohort : 'active'
      @page, @per_page = [page.to_i, 1].max, per_page.to_i.clamp(10, 50)
      @property_id = property_id.to_s
      @odd_only = odd_only == '1'
    end

    def call
      evidence = Health::Evidence.new(website: @website)
      @total_pages, @inspected_pages = evidence.total_pages, evidence.pages.size
      @properties = Property.joins(:sources).where(sources: { website_id: @website.id }).distinct.order(:id).to_a
      @property = @properties.find { |item| item.id.to_s == @property_id }
      raise ArgumentError, 'Property is outside this Website' if @property_id.present? && !@property
      @scope = @cohort
      groups = case @cohort
      when 'current' then evidence.current_resolved
      when 'unresolved' then evidence.groups.slice(*evidence.temporal_reason_groups.values.flatten)
      when 'historical' then evidence.historical
      when 'all' then evidence.groups
      else evidence.groups.except(*evidence.historical.keys)
      end
      selected = Statement.where(webpage_id: evidence.pages.map(&:id), selected_individual: true,
        source_id: @website.sources.select(:id)).includes(:webpage, source: :property)
      effective = Statements::EffectiveSelection.apply(selected).includes(:webpage, source: :property).group_by(&:webpage_id)
      list = groups.map do |identity, pages|
        fields = pages.flat_map { |member| effective.fetch(member.id, []) }.group_by { |row| row.source.property.label }
        title = Array(fields['Title']).sort_by { |row| [row.source.language == @website.default_language ? 0 : 1, row.id] }.first&.cache.presence || identity
        targets = @property ? fields.values.flatten.select { |row| row.source.property_id == @property.id } : fields.values.flatten
        problems = targets.count { |row| row.status.in?(%w[problem missing]) }
        changed = targets.count { |row| row.status.in?(%w[initial updated]) }
        conflicts = targets.group_by { |row| [row.source.property_id, row.source.language] }.count { |_, owners| owners.size > 1 }
        missing = %w[Title Dates Location].count { |label| fields[label].blank? && (label != 'Location' || fields['VirtualLocation'].blank?) }
        { identity: identity, title: title, pages: pages, fields: fields, targets: targets,
          pending: pages.any?(&:resource_list_identity_pending?), attention: problems + changed + missing + conflicts,
          priority: pages.any?(&:resource_list_identity_pending?) || problems.positive? || missing.positive? || conflicts.positive? ? 0 : changed.positive? ? 1 : 2,
          cohort: evidence.current_resolved.key?(identity) ? 'Current' : evidence.historical.key?(identity) ? 'Confirmed history' : 'Time unresolved' }
      end
      @patterns = Patterns.call(list.flat_map { |row| row[:targets] })
      list.each do |row|
        row[:oddities] = row[:targets].flat_map { |target| patterns[:findings].fetch(target.id, []).map { |reason| [target, reason] } }
        row[:attention] += row[:oddities].size
        row[:priority] = [row[:priority], 1].min if row[:oddities].any?
      end
      list.select! { |row| row[:oddities].any? } if @odd_only
      list.select! { |row| [row[:identity], row[:title], row[:targets].map(&:cache).join(' ')].join(' ').downcase.include?(@term) } if @term.present?
      list.sort_by! { |row| @sort == 'title' ? [row[:title].downcase, row[:identity]] : [row[:priority], -row[:attention], row[:title].downcase, row[:identity]] }
      list.reverse! if @direction == 'desc'
      @total_events = list.size
      @rows = WillPaginate::Collection.create(@page, @per_page, list.size) { |pager| pager.replace(list.slice((@page - 1) * @per_page, @per_page) || []) }
      self
    end
  end
end
