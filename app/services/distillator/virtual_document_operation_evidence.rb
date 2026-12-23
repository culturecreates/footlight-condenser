# frozen_string_literal: true

require "addressable/uri"
require "time"

module Distillator
  # Read-only manifest metadata for virtual Event rows. Never load document
  # bodies, use a stale fragment cache, or infer extraction from verification.
  module VirtualDocumentOperationEvidence
    def self.for_pages(pages, as_of:)
      event_class_ids = RdfsClass.where(name: "Event").pluck(:id).to_set
      events = pages.select { |page| event_class_ids.include?(page.rdfs_class_id) }
      return {} if events.empty?

      collections = VirtualDocumentCollection.where(website_id: events.map(&:website_id).uniq)
        .includes(:resource_list).group_by(&:website_id)
      members = events.filter_map do |page|
        collection = collections.fetch(page.website_id, []).find { |item| page.url.to_s.start_with?("#{item.source_url}#") }
        [page, collection] if collection
      end
      return {} if members.empty?

      generations = VirtualDocumentSnapshot.where(collection_id: members.map { |_, collection| collection.id }.uniq,
        created_at: ..as_of, verified_at: ..as_of)
        .select(Arel.sql("DISTINCT ON (collection_id) distillator_virtual_document_generations.*"))
        .order(Arel.sql("collection_id, id DESC")).index_by(&:collection_id)
      # Project only the exact saved-input evidence used here, not full
      # Statement values, dependencies or execution transcripts.
      saved_inputs = Statement.where(webpage_id: members.map { |page, _| page.id },
        selected_individual: true, manual: [false, nil], cache_refreshed: ..as_of)
        .pluck(:webpage_id, :cache_refreshed,
          Arel.sql("fetch_provenance #>> '{saved,recorded_at}'"),
          Arel.sql("fetch_provenance #>> '{saved,result}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,virtual_collection_id}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,virtual_generation_id}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,virtual_record_id}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,fingerprint}'")).group_by(&:first)

      bindings = VirtualEventIdentity.where(collection_id: members.filter_map { |_, collection| collection.id if collection.canonical_identity? }).index_by { |row| [row.collection_id, row.record_id] }
      members.to_h do |page, collection|
        generation = generations[collection.id]
        facts = document_evidence(page, collection, generation, saved_inputs.fetch(page.id, []), as_of)
        if collection.canonical_identity?
          binding = bindings[[collection.id, facts[:record_id]]]
          facts[:canonical_identity] = { state: binding&.activated_at ? :activated : :pending, canonical_url: binding&.canonical_url,
            rdf_uri: binding&.rdf_uri, issue: binding&.last_issue, legacy_webpage_id: binding&.legacy_webpage_id }
        end
        [page.id, facts]
      end
    end

    def self.document_evidence(page, collection, generation, saves, as_of)
      facts = { collection_id: collection.id, resource_list_id: collection.resource_list_id,
        generation_id: generation&.id, collection_verified_at: generation&.verified_at,
        scheduled: collection.scheduled_single_array?,
        state: :unknown, present: nil, current_generation_statement_count: nil }
      return facts unless generation && collection.root_matches?(collection.resource_list)

      id = Addressable::URI.unencode_component(page.url.delete_prefix("#{collection.source_url}#"))
      return facts unless VirtualDocumentInput.url_for(collection, id) == page.url

      entry = generation.manifest[id]
      return facts.merge(record_id: id) unless entry

      present = entry.fetch("present") == true
      verified = Time.iso8601(entry.fetch("verified_at"))
      changed = Time.iso8601(entry.fetch("changed_at"))
      state = if !present
        :missing
      elsif verified < as_of - TransitionEventInventory::MAX_LIST_AGE
        :stale
      else
        :fresh
      end
      changes = generation.inventory_changes
      outcome = %w[missing reappeared new changed unchanged].find { |kind| changes.fetch("#{kind}_ids").include?(id) }
      matched = if present
        saves.filter_map do |_, stamp, recorded, result, collection_id, generation_id, record_id, fingerprint|
          next unless stamp && recorded == stamp.utc.iso8601(6) && result.in?(%w[saved empty])
          stamp if [collection_id, generation_id, record_id, fingerprint] ==
            [collection.id.to_s, generation.id.to_s, id, entry.fetch("sha256")]
        end
      else
        []
      end
      facts.merge(record_id: id, present: present, state: state, change_kind: outcome, verified_at: verified,
        changed_at: changed, sha256: entry.fetch("sha256"), current_generation_statement_count: matched.size,
        latest_current_generation_save_at: matched.max)
    rescue Addressable::URI::InvalidURIError, ArgumentError, KeyError
      facts
    end
    private_class_method :document_evidence
  end
end
