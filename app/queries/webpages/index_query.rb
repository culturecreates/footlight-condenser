module Webpages
  class IndexQuery
    FILTER_KEYS = %i[
      term
      website_id
      language
      rdfs_class_id
      rdfs_class
      archive_state
      event_state
      url_kind
      publishable
      scope
      include_all
    ].freeze

    DEFAULT_SORT = "url".freeze
    DEFAULT_DIRECTION = "asc".freeze
    DEFAULT_PER_PAGE = 25
    MAX_PER_PAGE = 100

    SORT_COLUMNS = {
      "url" => :url,
      "website_id" => :website_id,
      "language" => :language,
      "updated_at" => :updated_at
    }.freeze

    def self.call(...)
      new(...).call
    end

    def self.normalize_filters(filters:, website: nil, params: nil, default_scope: :publishable_event_pages)
      new(
        filters: filters,
        website: website,
        params: params,
        default_scope: default_scope,
        sort: DEFAULT_SORT,
        direction: DEFAULT_DIRECTION,
        page: nil,
        per_page: nil,
        paginate: false
      ).normalized_filters
    end

    def self.scope(filters: nil, website: nil, params: nil, default_scope: :publishable_event_pages)
      new(
        filters: filters,
        website: website,
        params: params,
        default_scope: default_scope,
        sort: DEFAULT_SORT,
        direction: DEFAULT_DIRECTION,
        page: nil,
        per_page: nil,
        paginate: false
      ).scope
    end

    def initialize(filters: nil, website: nil, params: nil, default_scope: :publishable_event_pages, sort:, direction:, page: nil, per_page: nil, paginate: true)
      @website = website
      @default_scope = default_scope.to_sym
      @filters = normalize_filters(filters: filters, params: params)
      @sort = SORT_COLUMNS.key?(sort.to_s) ? sort.to_s : DEFAULT_SORT
      @direction = %w[asc desc].include?(direction.to_s) ? direction.to_s : DEFAULT_DIRECTION
      @page = page
      @per_page = per_page
      @paginate = paginate
    end

    def call
      scope = base_scope
      scope = apply_filters(scope)
      scope = scope.order(SORT_COLUMNS.fetch(sort) => direction.to_sym)

      paginate ? scope.paginate(page: page, per_page: per_page) : scope
    end

    def scope
      apply_filters(base_scope)
    end

    def normalized_filters
      filters
    end

    private

    attr_reader :filters, :sort, :direction, :page, :per_page, :paginate, :website, :default_scope

    def base_scope
      return website.webpages if include_all_scope? && website.present?
      return Webpage.all if include_all_scope?

      default_base_scope
    end

    def apply_filters(scope)
      scope = scope.where(website_id: OperatorWebsiteScope.active_ids) if filters[:operational_only]
      scope = filter_term(scope)
      scope = scope.where(website_id: filters[:website_id]) if filters[:website_id].present?
      scope = scope.where(language: filters[:language]) if filters[:language].present?
      scope = filter_rdfs_class(scope)
      scope = filter_url_kind(scope)
      scope = filter_publishable(scope)
      scope = filter_archive_state(scope)
      filter_event_state(scope)
    end

    def filter_term(scope)
      return scope unless filters[:term].present?

      pattern = "%#{filters[:term].downcase}%"
      scope.where("LOWER(url) LIKE :pattern OR LOWER(rdf_uri) LIKE :pattern", pattern: pattern)
    end

    def filter_rdfs_class(scope)
      return scope.where(rdfs_class_id: filters[:rdfs_class_id]) if filters[:rdfs_class_id].present?
      return scope unless filters[:rdfs_class].present?

      case filters[:rdfs_class].to_s
      when "Other"
        scope.left_outer_joins(:rdfs_class)
             .where("rdfs_classes.id IS NULL OR rdfs_classes.name NOT IN (?)", Distillator::WebsiteWebpageSummary::CLASS_BUCKETS)
      else
        scope.joins(:rdfs_class).where(rdfs_classes: { name: filters[:rdfs_class].to_s })
      end
    end

    def filter_url_kind(scope)
      case filters[:url_kind].to_s
      when "public"
        scope.public_source_urls
      when "internal"
        scope.internal_uris
      else
        scope
      end
    end

    def filter_publishable(scope)
      case filters[:publishable].to_s
      when "true"
        scope.publishable
      when "false"
        return scope unless filters[:scope].to_s == "all"

        scope.not_publishable
      else
        scope
      end
    end

    def normalize_filters(filters:, params:)
      raw = (filters || params || {}).to_h.symbolize_keys
      raw[:website_id] ||= website&.id
      raw[:event_state] = nil unless raw[:event_state].to_s.in?(%w[active all archived])
      raw[:scope] = "all" if raw[:include_all].to_s == "true"
      # Explicit historical exploration must not remain trapped in the default
      # publishable/upcoming-only scope.
      # Existing 'Archived' drilldowns are intentional history requests.
      # Don't combine them with the new routine active-only default.
      raw[:event_state] = "all" if raw[:archive_state].to_s == "archived" && raw[:event_state].to_s == "active"
      raw[:scope] = "all" if raw[:event_state].to_s.in?(%w[all archived]) || raw[:archive_state].to_s == "archived"
      raw[:scope] = nil unless raw[:scope].to_s == "all"
      raw[:publishable] = nil if raw[:scope].blank?
      raw.except(:include_all).compact_blank
    end

    def default_base_scope
      relation =
        if website.present?
          website.webpages
        else
          Webpage.all
        end

      case default_scope
      when :publishable_event_pages
        relation.publishable_event_pages
      else
        relation.public_send(default_scope)
      end
    end

    def include_all_scope?
      filters[:scope].to_s == "all"
    end

    def filter_event_state(scope)
      case filters[:event_state].to_s
      when "active"
        scope.without_old_event_pages
      when "archived"
        scope.where(id: Webpage.old_event_pages.select(:id))
      else
        scope
      end
    end

    def filter_archive_state(scope)
      case filters[:archive_state].to_s
      when "archived"
        scope.where("archive_date <= ?", Time.zone.now)
      when "active"
        scope.where("archive_date IS NULL OR archive_date > ?", Time.zone.now)
      else
        scope
      end
    end
  end
end
