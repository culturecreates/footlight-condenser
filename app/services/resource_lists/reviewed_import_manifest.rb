# frozen_string_literal: true

require "digest"
require "json"
require "set"

module ResourceLists
  # Read-only, website-scoped preview of the exact EN/FR mappings that a
  # reviewer has explicitly accepted. This is NOT a Webpage creator, an
  # RDF migration, nor a proof that the live calendar capture is complete.
  #
  # A future importer must independently verify complete source traversal,
  # pin this manifest and the selected-list snapshot inside its transaction,
  # and recheck all RDF/URL ownership. The mere existence of this object
  # never grants import permission.
  class ReviewedImportManifest
    Entry = Struct.new(:en_url, :fr_url, :reviewer, :decision_id, :action,
      :rdf_uri, :state, :existing_webpage_ids, :blockers, keyword_init: true)
    Result = Struct.new(:status, :entries, :blockers, :unreviewed_en_count,
      :unreviewed_fr_count, :digest, :import_authorized, keyword_init: true)

    def self.identity(value) = value.to_s.sub(/\Afootlight:/, "http://kg.footlight.io/resource/")

    # Shared by the reconciliation preview and the atomic importer. A URI
    # Source proposes keys; an existing Event always owns its established URI.
    def self.resolve_identity(website:, candidates:, lock: false)
      urls = candidates.map { |item| item.fetch(:url) }
      scope = website.webpages.where(url: urls).includes(:rdfs_class).order(:id)
      scope = scope.lock if lock
      pages = scope.to_a
      issues = []
      issues << "Multiple incompatible URI List keys were saved for one URL" if candidates.any? { |item| item[:key] == :conflict }
      issues << "Duplicate existing URL owners" if pages.group_by(&:url).any? { |_, rows| rows.size > 1 }
      pages.each do |page|
        item = candidates.find { |candidate| candidate[:url] == page.url }
        issues << "Existing URL class or language conflicts with discovery" unless page.rdfs_class.name == "Event" && page.language == item[:language]
      end
      issues << "Reviewed acquisition identity needs explicit review" if pages.any? { |page| page.resource_list_identity_pending? && page.statements.where(manual: true, selected_individual: true).exists? }
      established = pages.reject(&:resource_list_identity_pending?).map(&:rdf_uri).uniq
      issues << "Existing EN/FR RDF identities conflict" if established.map { |key| identity(key) }.uniq.size > 1
      proposal = candidates.find { |item| item[:language] == website.default_language } || candidates.first
      chosen = established.first || proposal&.fetch(:key)
      issues << "No unambiguous RDF identity available" if chosen.blank?
      keys = (candidates.map { |item| item[:key] } + established).compact.map { |key| identity(key) }.uniq
      aliases = keys.flat_map { |key| [key, key.sub("http://kg.footlight.io/resource/", "footlight:")] }.uniq
      owners = Webpage.where(rdf_uri: aliases).order(:id)
      owners = owners.lock if lock
      owners = owners.to_a
      owners.each do |owner|
        next if owner.website_id == website.id && urls.include?(owner.url)
        retained = owner.website_id == website.id && owner.rdfs_class.name == "Event" && candidates.one? && pages.one? &&
          owner.language != candidates.first[:language] && identity(owner.rdf_uri) == identity(chosen)
        unless retained
          issues << (owner.website_id != website.id ? "RDF identity is present on another website; cross-website ownership needs review" : "RDF identity already has an unrelated owner")
        end
      end
      chosen_owners = owners.select { |owner| identity(owner.rdf_uri) == identity(chosen) }
      issues << "RDF identity has duplicate language owners" if chosen_owners.group_by(&:language).any? { |_, rows| rows.size > 1 }
      { rdf_uri: chosen, pages: pages, blockers: issues.uniq }
    end

    def self.call(website:, audit: nil, decisions: nil, statuses: nil)
      audit ||= StoredPairingAudit.call(website: website)
      decisions ||= PairingReviewDecision.latest_for(website)
      statuses ||= PairingReviewStatus.call(website: website, audit: audit, decisions: decisions)
      new(website: website, audit: audit, decisions: decisions, statuses: statuses).call
    end

    def initialize(website:, audit:, decisions:, statuses:)
      @website, @audit, @decisions, @statuses = website, audit, decisions, statuses
    end

    def call
      raise ArgumentError, "Website must be persisted" unless @website&.persisted?
      sources = Array(@audit.sources)
      inventories = %w[en fr].to_h do |lang|
        [lang, sources.select { |source| source[:language] == lang }
          .flat_map { |source| source.fetch(:cards, []).map { |card| card.fetch(:url) } }.uniq]
      end

      blockers = []
      blockers << "Independent live pagination and completeness evidence has not been certified" # always
      unless @audit.natural&.status == "comparison_ready" && sources.all? { |source| source[:valid] } &&
          inventories.values.all?(&:present?)
        blockers << "Saved EN/FR inventory is incomplete, invalid or unverified"
      end
      blockers << "Selected URL lists lack consistent capture timestamps" if sources.any? { |source| source[:refreshed_at].nil? }
      blockers << "Selected URL lists are stale" if sources.any? { |source| source[:refreshed_at] && source[:refreshed_at] < 48.hours.ago }

      current = @decisions.values.reject { |decision| decision.action == "automatic" }
      reviewed_pairs = current.select { |decision| decision.action == "pair" }
      paired_fr = reviewed_pairs.group_by(&:fr_url).transform_values(&:size)
      urls = current.flat_map { |decision| [decision.en_url, decision.fr_url] }.compact.uniq
      # Include non-Event pages to catch existing URL ownership, not just Event rows.
      known_pages = @website.webpages.where(url: urls).includes(:rdfs_class).index_by(&:url)
      entries = current.sort_by(&:id).map do |decision|
        issues = Array(@statuses[decision.en_url]&.issues).dup
        en_url, fr_url = decision.en_url, decision.fr_url
        en_page, fr_page = known_pages[en_url], known_pages[fr_url]
        if decision.action == "unpair"
          Entry.new(en_url: en_url, fr_url: nil, reviewer: decision.reviewer,
            decision_id: decision.id, action: "unpair", state: "excluded_by_review",
            existing_webpage_ids: [en_page&.id].compact, blockers: issues.uniq)
        else
          issues << "FR counterpart is assigned to more than one reviewed EN URL" if paired_fr.fetch(fr_url, 0) > 1
          issues << "EN/FR URLs are identical" if en_url == fr_url
          { "en" => en_page, "fr" => fr_page }.each do |lang, page|
            issues << "Existing #{lang.upcase} URL belongs to a non-Event Webpage" if page && page.rdfs_class&.name != "Event"
            issues << "Existing #{lang.upcase} Webpage has incorrect language" if page && page.language != lang
          end
          resolved = self.class.resolve_identity(website: @website, candidates: [
            { url: en_url, language: "en", key: key_for(sources, "en", en_url) },
            { url: fr_url, language: "fr", key: key_for(sources, "fr", fr_url) }
          ])
          identity = resolved[:rdf_uri]
          issues.concat(resolved[:blockers])
          state = if issues.any?
            "blocked"
          elsif en_page && fr_page
            "already_present"
          elsif en_page
            "propose_create_fr"
          elsif fr_page
            "propose_create_en"
          else
            "propose_create_both"
          end
          Entry.new(en_url: en_url, fr_url: fr_url, reviewer: decision.reviewer,
            decision_id: decision.id, action: "pair", rdf_uri: identity, state: state,
            existing_webpage_ids: [en_page&.id, fr_page&.id].compact, blockers: issues.uniq)
        end
      end

      reviewed_en = current.map(&:en_url).to_set
      reviewed_fr = reviewed_pairs.map(&:fr_url).to_set
      unreviewed_en = (inventories["en"] - reviewed_en.to_a).size
      unreviewed_fr = (inventories["fr"] - reviewed_fr.to_a).size
      blockers << "Reviewed mappings contain conflicts" if entries.any? { |entry| entry.blockers.any? }
      digest = Digest::SHA256.hexdigest(JSON.generate([
        @website.id, PairingReview.inventory_digest(@audit),
        current.map { |decision| [decision.id, decision.en_url, decision.fr_url, decision.action] },
        entries.map { |entry| [entry.en_url, entry.fr_url, entry.rdf_uri, entry.state, entry.existing_webpage_ids, entry.blockers] }
      ]))
      Result.new(status: blockers.one? ? "preview_only" : "blocked",
        entries: entries, blockers: blockers.uniq, unreviewed_en_count: unreviewed_en,
        unreviewed_fr_count: unreviewed_fr, digest: digest, import_authorized: false)
    end

    private

    def key_for(sources, language, url)
      values = sources.select { |source| source[:language] == language }
        .flat_map { |source| source.fetch(:cards, []).filter_map { |card| card[:key] if card[:url] == url } }
        .map(&:to_s).reject(&:blank?).uniq
      return :conflict if values.size > 1

      values.first
    end
  end
end
