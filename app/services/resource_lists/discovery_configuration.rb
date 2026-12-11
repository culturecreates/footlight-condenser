# frozen_string_literal: true

module ResourceLists
  # One currency check for live discovery and its consumers. Include linked
  # ResourceList owners, library revisions and protected selected overrides.
  module DiscoveryConfiguration
    def self.event_extraction_digest(page)
      copy = page.dup
      copy.resource_list_identity_pending = true
      sources = Statements::RefreshWebpageStatementsService.sources_for_webpage(copy, default_language: page.website.default_language)
      Digest::SHA256.hexdigest(JSON.generate([
        sources.sort_by(&:id).map { |source| [source.id, source.algorithm_value, source.selected, source.render_js, source.property.attributes] },
        DslLibraryEntry.order(:id).pluck(:id, :updated_at)
      ]))
    end

    def self.digest(website)
      lists = Distillator::TransitionEventInventory.list_pages(website.id).order(:id).to_a
      owners = ([website.id] + lists.map(&:website_id)).uniq.sort
      configurations = Website.where(id: owners).order(:id).map do |owner|
        [owner.id, Distillator::TransitionFingerprint.configuration(owner)]
      end
      statements = Statement.joins(source: :property).where(webpage_id: lists.map(&:id))
        .where(properties: { label: GroupTest::REQUIRED_LABELS + GroupTest::OPTIONAL_LABELS }).order(:id)
        .pluck(:id, :webpage_id, :source_id, :selected_individual, :manual, :cache, :status,
          "properties.label", "sources.algorithm_value")
      # Ordinary cache refreshes are not configuration changes. A manual
      # override's value is configuration and must invalidate old diagnostics.
      statements.map! do |id, page_id, source_id, selected, manual, cache, status, label, algorithm|
        configured_value = manual || (label == "RDF Class" && algorithm.to_s.strip.start_with?("manual="))
        [id, page_id, source_id, selected, manual, (cache if configured_value), (status if configured_value)]
      end
      values = [
        "dsl_order_reconciliation_v2",
        Distillator::TransitionEventInventory.definition_digest(website.id), configurations, statements,
        website.reload.attributes.slice("resource_list_refresh_plan", "auto_pair_events", "exclude_past_events", "pairing_verification_mode")
      ]
      values << EventLifecycle::Policy.identity_for(website) if website.exclude_past_events?
      Digest::SHA256.hexdigest(JSON.generate(values))
    end
  end
end
