# frozen_string_literal: true

module SourceTests
  # Choose diagnostic inputs from saved evidence only. A category is not an
  # assertion that the saved value is correct, current, or reproducible.
  class RepresentativeSamples
    LIMIT = 5
    PRIORITY = %i[problem missing empty single multiple structured other].freeze
    Sample = Struct.new(:webpage_id, :category, :label, :rank, keyword_init: true)

    def self.current_scope(source)
      CachedRun.sample_scope(source).without_old_event_pages
    end

    # Match the operational Source language admission for absent Statements.
    # Existing Statements are already evidence of a relationship to the Source.
    def self.absent_scope(source)
      pages = current_scope(source)
      pages = if source.language == ""
        pages.where(language: source.website.default_language).or(pages.where(resource_list_identity_pending: true))
      else
        pages.where(language: source.language)
      end
      pages.where.not(id: source.statements.select(:webpage_id))
    end

    def self.classify(cache, status)
      return [:problem, "Problem status"] if status == "problem"
      return [:missing, "Missing status"] if status == "missing"
      value = begin
        JSON.parse(cache.to_s)
      rescue JSON::ParserError
        cache
      end
      values = value.is_a?(Array) ? value : [value]
      if values.any? { |item| item.is_a?(Array) || item.is_a?(Hash) }
        return [:structured, "Structured value"]
      end
      present = values.reject { |item| item.nil? || (item.is_a?(String) && item.strip.empty?) }
      return [:empty, "Empty saved value"] if present.empty?
      if present.all? { |item| item.is_a?(String) || item.is_a?(Numeric) }
        return [:single, "Single saved value"] if present.one?
        return [:multiple, "Multiple saved values (#{present.size})"]
      end
      [:other, "Other saved value"]
    end

    def self.call(source)
      buckets = {}
      additional = {}
      scope = source.statements.where(manual: false, webpage_id: current_scope(source).select(:id))
      # Scan in batches, retaining only the best candidate in each category.
      scope.select(:id, :webpage_id, :cache, :status, :cache_refreshed, :updated_at).find_each do |statement|
        category, label = classify(statement.cache, statement.status)
        rank = [(statement.cache_refreshed || statement.updated_at).to_f, statement.id]
        sample = Sample.new(webpage_id: statement.webpage_id, category: category, label: label, rank: rank)
        previous = buckets[category]
        buckets[category] = sample if previous.nil? || (rank <=> previous.rank) == 1
        # When fewer than five categories exist, consider genuinely different
        # value shapes, rather than selecting five arbitrary examples.
        if %i[single multiple structured other].include?(category)
          shape = value_shape(statement.cache)
          key = [category, shape]
          previous_shape = additional[key]
          additional[key] = sample if previous_shape.nil? || (rank <=> previous_shape.rank) == 1
        end
      end
      # Distinguish a missing row from a saved empty answer. Prefer the
      # recorded missing status if present; otherwise choose an absent row.
      unless buckets[:missing]
        page = absent_scope(source).order(updated_at: :desc, id: :desc).first
        if page
          buckets[:missing] = Sample.new(webpage_id: page.id, category: :missing, label: "No saved Statement", rank: [page.updated_at.to_f, page.id])
        end
      end
      selected = PRIORITY.filter_map { |category| buckets[category] }.first(LIMIT)
      extras = additional.values.sort_by(&:rank).reverse
      (selected + extras).uniq(&:webpage_id).first(LIMIT)
    end

    def self.value_shape(cache)
      value = JSON.parse(cache.to_s)
      items = value.is_a?(Array) ? value : [value]
      types = items.map { |item| item.is_a?(Numeric) ? "number" : item.class.name }.uniq.sort
      [value.is_a?(Array), [items.size, 5].min, types]
    rescue JSON::ParserError
      [false, 1, ["String"]]
    end
    private_class_method :value_shape
  end
end
