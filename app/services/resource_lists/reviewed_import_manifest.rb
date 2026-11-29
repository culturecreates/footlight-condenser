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
      candidate_keys = current.filter_map do |decision|
        next unless decision.action == "pair"
        [key_for(sources, "en", decision.en_url), key_for(sources, "fr", decision.fr_url)]
      end.flatten.compact.uniq
      known_owners = @website.webpages.where(rdf_uri: candidate_keys + known_pages.values.map(&:rdf_uri))
        .pluck(:rdf_uri, :url).group_by(&:first)
      foreign_keys = Webpage.where(rdf_uri: candidate_keys + known_pages.values.map(&:rdf_uri))
        .where.not(website_id: @website.id).distinct.pluck(:rdf_uri).to_set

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
          en_key, fr_key = key_for(sources, "en", en_url), key_for(sources, "fr", fr_url)
          if en_key == :conflict || fr_key == :conflict
            issues << "Multiple incompatible URI List keys were saved for one URL"
          elsif en_key.blank? || fr_key.blank?
            issues << "Both URLs need an unambiguous selected URI List identity before proposing creation" unless en_page && fr_page
          elsif en_key != fr_key
            issues << "EN/FR selected URI List identities disagree"
          end

          identities = [en_page, fr_page].compact.map(&:rdf_uri).reject(&:blank?).uniq
          issues << "Existing EN/FR RDF identities conflict" if identities.size > 1
          identity = identities.one? ? identities.first : (en_key if en_key.present? && en_key != :conflict && en_key == fr_key)
          if identities.one? && en_key.present? && fr_key.present? &&
              en_key != :conflict && fr_key != :conflict &&
              (en_key != identity || fr_key != identity)
            issues << "Selected URI List identity disagrees with preserved existing RDF identity"
          end
          issues << "No unambiguous RDF identity available" if identity.blank?
          if identity.present?
            owners = known_owners.fetch(identity, []).map(&:last).uniq
            issues << "RDF identity already belongs to a third URL on this website" if (owners - [en_url, fr_url]).any?
            issues << "RDF identity is present on another website; cross-website ownership needs review" if foreign_keys.include?(identity)
          end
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
