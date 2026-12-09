# frozen_string_literal: true

module Health
  # Read-only per-class inventories for the Website Health type tabs.
  # These are saved Condenser Webpage records, not independently verified
  # resources in Console or Artsdata. Keep the two ownership boundaries clear.
  class TypeInventory
    TYPES = {
      "event" => ["Events", "Event"],
      "resource_list" => ["ResourceLists", "ResourceList"],
      "person" => ["People", "Person"],
      "place" => ["Places", "Place"],
      "organization" => ["Organizations", "Organization"],
      "webpage" => ["WebPage class", "WebPage"],
      "other" => ["Other", nil]
    }.freeze
    KNOWN_CLASSES = TYPES.values.filter_map(&:last).freeze

    def self.call(website:, selected: "event", assessment: {})
      new(website, selected, assessment).call
    end

    def initialize(website, selected, assessment)
      @website = website
      @selected = TYPES.key?(selected.to_s) ? selected.to_s : "event"
      @assessment = assessment
      @event = assessment[:pipeline] || {}
    end

    def call
      totals = @website.webpages.joins(:rdfs_class).group("rdfs_classes.name").count
      lists = Distillator::TransitionEventInventory.list_pages(@website.id)
      tab_counts = TYPES.transform_values do |_label, name|
        case name
        when "ResourceList" then lists.count
        when nil then totals.reject { |kind, _| KNOWN_CLASSES.include?(kind) }.values.sum
        else totals.fetch(name, 0)
        end
      end
      # Tab counts must be stable when switching types. Event Health assesses
      # saved public Event webpages, including archived rows; internal Event URI
      # rows (if any) are not the same source cohort.
      tab_counts["event"] = @event[:total_saved_event_pages] ||
        @website.webpages.event_pages.public_source_urls.count

      scope = case @selected
      when "resource_list" then lists
      when "other" then @website.webpages.joins(:rdfs_class).where.not(rdfs_classes: { name: KNOWN_CLASSES })
      else
        @website.webpages.joins(:rdfs_class).where(rdfs_classes: { name: TYPES.fetch(@selected).last })
      end
      scope = Webpage.where(id: scope.select("webpages.id"))
      total = scope.count
      refreshed = Statement.joins(:source).where(webpage_id: scope.select(:id),
        selected_individual: true, sources: { selected: true }).where.not(cache_refreshed: nil)
        .distinct.count(:webpage_id)
      { selected: @selected,
        tabs: TYPES.map { |key, (label, _name)| { key: key, label: label, count: tab_counts.fetch(key) } },
        total: total, public_urls: scope.public_source_urls.count, internal_uris: scope.internal_uris.count,
        with_selected_extraction: refreshed,
        without_selected_extraction: total - refreshed,
        distinct_rdf_keys: scope.where.not(rdf_uri: [nil, ""]).distinct.count(:rdf_uri),
        event: @event, assessment: @assessment }
    end
  end
end
