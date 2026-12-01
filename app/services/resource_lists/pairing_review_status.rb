# frozen_string_literal: true

require "set"

module ResourceLists
  # Read-only assessment of journal entries against CURRENT saved inventory.
  # Review history survives refreshes, but never implicitly remains verified
  # after source drift, disappearance, or established RDF identity conflicts.
  class PairingReviewStatus
    Result = Struct.new(:status, :issues, keyword_init: true)

    def self.call(website:, audit:, decisions:)
      new(website: website, audit: audit, decisions: decisions).call
    end

    def initialize(website:, audit:, decisions:)
      @website, @audit, @decisions = website, audit, decisions
    end

    def call
      current_digest = PairingReview.inventory_digest(@audit)
      inventories = %w[en fr].to_h do |language|
        [language, Array(@audit.sources).select { |source| source[:language] == language && source[:valid] }
          .flat_map { |source| source.fetch(:cards).map { |card| card.fetch(:url) } }.to_set]
      end
      reviewed = @decisions.values.reject { |decision| decision.action == "automatic" }
      paired_urls = reviewed.select { |decision| decision.action == "pair" }
      fr_counts = paired_urls.group_by(&:fr_url).transform_values(&:size)
      urls = reviewed.flat_map { |decision| [decision.en_url, decision.fr_url] }.compact.uniq
      stored = @website.webpages.event_pages.where(resource_list_identity_pending: false, url: urls).pluck(:url, :rdf_uri).to_h

      @decisions.transform_values do |decision|
        next Result.new(status: "automatic", issues: []) if decision.action == "automatic"

        issues = []
        issues << "EN URL missing from current selected inventory" unless inventories["en"].include?(decision.en_url)
        if decision.action == "pair"
          issues << "FR URL missing from current selected inventory" unless inventories["fr"].include?(decision.fr_url)
          issues << "FR counterpart assigned more than once" if fr_counts.fetch(decision.fr_url, 0) > 1
          if stored[decision.en_url].present? && stored[decision.fr_url].present? &&
              ReviewedImportManifest.identity(stored[decision.en_url]) != ReviewedImportManifest.identity(stored[decision.fr_url])
            issues << "Existing RDF identities conflict"
          end
        end
        issues << "Selected-list snapshot changed since review" if decision.inventory_digest != current_digest
        Result.new(status: issues.empty? ? "current_review" : "needs_revalidation", issues: issues)
      end
    end
  end
end
