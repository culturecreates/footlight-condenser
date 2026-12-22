# frozen_string_literal: true

module Health
  # Same candidate, primary selection and ordering policy as Central Action.
  # This read-only snapshot does not run a fleet-wide Health assessment.
  module CentralActionRanks
    def self.capture(sites, as_of: Time.current, resource_lists: nil)
      ids = sites.map(&:id)
      inventories = Distillator::WebsiteInventoryFreshness.for_websites(ids, as_of: as_of, diagnostics: true)
      validations = Distillator::WebsiteValidationHistory.for_websites(sites, inventories: inventories)
      refreshes = RefreshObservation.for_websites(sites, as_of: as_of)
      resource_lists ||= ResourceListObservation.for_websites(sites, as_of: as_of, inventories: inventories, refreshes: refreshes)
        .transform_values { |row| ResourceListObservation.compact(row) }
      actions = Distillator::WebsiteActionSummary.for_websites(sites, inventories: inventories, validations: validations,
        eligible_ids: Distillator::EventSiteSelection.eligible_ids(sites),
        running: Distillator::WebsiteActionSummary.running_for(ids),
        deliveries: DeliveryExpectation.for_websites(sites, as_of: as_of), refreshes: refreshes, resource_lists: resource_lists, as_of: as_of)
      primary = primary_actions(actions, "all")
      { actions: actions, primary: primary, resource_lists: resource_lists, sites: ordered_sites(sites.sort_by { |site| [site.name.to_s.downcase, site.id] }, primary) }
    end

    def self.primary_actions(actions, filter)
      actions.transform_values do |items|
        match = items.find { |action| action.matches?(filter) }
        next unless match
        original = items.first.takes_precedence? ? items.first : match
        # Preserve progress/admission semantics; only reorder ranked findings.
        next original unless original.priority.in?(%i[p0 p1 p2])
        ranked = items.select { |item| item.priority.in?(%i[p0 p1 p2]) && (item.matches?(filter) || item == original) }
        next original unless ranked.any? { |item| item.evidence&.key?(:priority_adjustment) }
        ranked.each_with_index.min_by { |item, index| [(item.evidence || {}).fetch(:effective_priority, item.rank), item.rank, index] }.first
      end
    end

    def self.ordered_sites(sites, primary)
      sites.each_with_index.sort_by do |site, index|
        action = primary[site.id]
        rank = RankingProjection.for_action(site, action)
        rank ? [0, *rank.key, index] : [1, action&.rank || 5, index]
      end.map(&:first)
    end

    # Visual encoding, not a second intervention ranking. The BI threshold is
    # provisional and explicit. Unranked actions are not proof of Health.
    def self.zone(rank)
      return :observe unless rank
      urgent = rank.effective_priority <= 1
      important = rank.client || rank.importance >= 50
      urgent ? (important ? :now : :quick) : (important ? :plan : :observe)
    end
  end
end
