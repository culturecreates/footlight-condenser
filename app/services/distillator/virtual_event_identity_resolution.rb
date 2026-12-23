# frozen_string_literal: true

module Distillator
  # One decision per stable JSON ID. Discovery remains a complete inventory;
  # each child refresh owns identity resolution and extraction independently.
  # A verified canonical URL is retained even when activation needs review.
  class VirtualEventIdentityResolution
    Hold = Class.new(StandardError)
    MANUAL_FIELDS = %w[cache status status_origin cache_refreshed cache_changed fetch_provenance].freeze

    def self.resolve!(collection:, webpage:, record_id:)
      binding = collection.event_identities.find_or_create_by!(record_id: record_id) { |row| row.website = collection.website }
      if binding.activated_at && binding.webpage_id == webpage.id
        unless webpage.rdf_uri == binding.rdf_uri && !webpage.virtual_canonical_identity_pending?
          raise Hold, "Activated identity no longer matches its virtual representation"
        end
        return binding
      end
      raise Hold, "Virtual Event is not admitted for identity adoption" unless webpage.virtual_canonical_identity_pending?
      if binding.webpage_id.present? && binding.webpage_id != webpage.id
        raise Hold, "Record identity belongs to another virtual webpage"
      end
      unless binding.canonical_url
        binding.update!(last_attempt_at: Time.current)
        url = VirtualCanonicalHead.resolve!(collection, record_id)
        binding.update!(canonical_url: url, resolution_method: "head", resolved_at: Time.current)
      end
      assign_uri!(binding, webpage) unless binding.rdf_uri
      binding.update!(webpage: webpage, last_issue: nil)
      binding
    rescue VirtualCanonicalHead::Invalid, Hold => error
      context = Pacing::Context.current
      context.deferral = nil if context&.deferral
      record_issue(binding, error.message)
      nil
    rescue Pacing::Deferred => error
      # This is a record-local identity hold, not a collection failure.
      # Respect the persisted host cooldown; retry on a future refresh.
      context = Pacing::Context.current
      context.deferral = nil if context
      record_issue(binding, "HEAD deferred: #{error.reason}")
      nil
    end

    # Explicit import of previously established publisher HEAD evidence.
    # No network, no change to any Webpage or Statement, no publication.
    def self.seed!(collection:, record_id:, canonical_url:)
      generation = VirtualDocumentStore.current_generation(collection: collection)
      raise Hold, "No verified collection inventory" unless generation
      VirtualDocumentStore.with_current_generation(collection: collection, generation_id: generation.id) do |locked|
        raise Hold, "Canonical identity is not configured" unless locked.canonical_identity?
        id = record_id.to_s
        raise Hold, "Unknown record ID" unless generation.manifest.key?(id)
        url = VirtualCanonicalHead.canonical_url!(locked, canonical_url)
        binding = locked.event_identities.find_or_create_by!(record_id: id) { |row| row.website = locked.website }
        if binding.canonical_url && binding.canonical_url != url
          raise Hold, "The record already has a different canonical URL"
        end
        binding.update!(canonical_url: url, resolution_method: "operator", resolved_at: Time.current) unless binding.canonical_url
        binding
      end
    end

    def self.activate!(binding:, webpage:)
      return if binding.activated_at && binding.webpage_id == webpage.id
      # Legacy ownership remains authoritative until a usable replacement is
      # ready. A held identity cannot poison that legacy Event's Statements.
      legacy = binding.legacy_webpage
      Webpage.transaction(requires_new: true) do
        webpage.lock!
        raise Hold, "Virtual Event identity was changed during resolution" unless webpage.virtual_canonical_identity_pending? &&
          binding.webpage_id == webpage.id
        legacy&.lock!
        if legacy
          unless legacy.rdf_uri == binding.rdf_uri && legacy.website_id == webpage.website_id &&
              legacy.rdfs_class_id == webpage.rdfs_class_id && legacy.language == webpage.language &&
              legacy.virtual_replaced_by_id.nil? && canonical_variants(binding.canonical_url).include?(legacy.url)
            raise Hold, "Original Event identity or ownership changed"
          end
          raise Hold, "Original URL belongs to an archived Event; review identity reuse" if legacy.archived_event? && binding.resolution_method != "operator"
        end
        if Webpage.where(rdf_uri: binding.rdf_uri).where.not(id: [webpage.id, legacy&.id].compact).exists?
          raise Hold, "Canonical RDF URI belongs to another representation"
        end
        inherit_manual_choices!(legacy, webpage) if legacy
        webpage.update!(rdf_uri: binding.rdf_uri, virtual_canonical_identity_pending: false)
        # Existing legacy Statements are never deselected, refreshed or
        # rewritten by this transition. Only their representation is retired.
        if legacy
          unless Events::ResourcePublishability.new(Webpage.event_pages.where(id: webpage.id)).publishable_resources.exists?
            raise Hold, "Replacement is not yet publishable; original Event retained"
          end
          legacy.update!(virtual_replaced_by: webpage)
          verify_export!(binding, webpage)
        end
        binding.update!(activated_at: Time.current, last_issue: nil)
      end
      nil
    rescue Hold => error
      webpage.reload
      binding.reload
      record_issue(binding, error.message)
      error.message
    end

    # Validate the same effective selections and conversion used for Artsdata,
    # within the ownership transaction. No publication or external fetch.
    def self.verify_export!(binding, webpage)
      rows = JsonldGenerator.load_all_statements([binding.rdf_uri]).fetch(binding.rdf_uri, [])
      controller = EventsController.new
      fields = rows.each_with_object({}) do |row, data|
        key = controller.make_key(row.source.property.label, row.source.language)
        data[key] = data.key?(key) ? { status: "problem" } : { cache: row.cache, status: row.status }
      end
      raise Hold, "Replacement does not satisfy Artsdata export eligibility" unless controller.event_publishable?(fields)
      graph = JSON.parse(JsonldGenerator.dump_events([binding.rdf_uri]))
      nodes = graph.is_a?(Array) ? graph : graph.fetch("@graph", [graph])
      unless nodes.any? { |node| node["@id"] == JsonldGenerator.full_uri(binding.rdf_uri) &&
          (Array(node["@type"]) & %w[http://schema.org/Event http://schema.org/EventSeries]).any? }
        raise Hold, "Replacement does not emit its established RDF root"
      end
    rescue JsonldGenerator::EventSeriesConversionError, Statements::EffectiveSelection::Conflict => error
      raise Hold, "Replacement conversion requires review: #{error.message}"
    end

    def self.assign_uri!(binding, webpage)
      variants = canonical_variants(binding.canonical_url)
      if VirtualEventIdentity.where(website_id: binding.website_id, canonical_url: variants).where.not(id: binding.id)
          .where.not(rdf_uri: nil).exists?
        raise Hold, "Canonical URL is already assigned to another JSON record"
      end
      originals = Webpage.where(website_id: binding.website_id, url: variants).to_a
      raise Hold, "Canonical URL matches multiple saved webpages" if originals.many?
      legacy = originals.first
      if legacy && (legacy.rdfs_class_id != webpage.rdfs_class_id || legacy.language != webpage.language ||
          legacy.resource_list_identity_pending? || legacy.virtual_canonical_identity_pending? || legacy.virtual_replaced_by_id.present?)
        raise Hold, "Canonical URL does not identify an available original Event"
      end
      # Exact publisher URL match reuses the actual saved URI. New Events
      # use the canonical slug, not a title guess or heuristic identifier.
      prefix = binding.website.test_copy_of_website_id ? "http://kg.footlight.io/resource/" : "footlight:"
      slug = URI.parse(binding.canonical_url).path.delete_suffix("/").split("/").last
      rdf_uri = legacy&.rdf_uri || "#{prefix}#{binding.website.seedurl}_#{slug}"
      if Webpage.where(rdf_uri: rdf_uri).where.not(id: [webpage.id, legacy&.id].compact).exists?
        raise Hold, "Canonical RDF URI belongs to another representation"
      end
      if VirtualEventIdentity.where(website_id: binding.website_id, rdf_uri: rdf_uri).where.not(id: binding.id).exists?
        raise Hold, "Canonical RDF URI is already assigned to another JSON record"
      end
      VirtualEventIdentity.transaction(requires_new: true) do
        binding.update!(rdf_uri: rdf_uri, legacy_webpage: legacy)
      end
    rescue ActiveRecord::RecordNotUnique
      binding.reload
      raise Hold, "Canonical RDF URI was concurrently assigned to another JSON record"
    end

    def self.canonical_variants(url)
      [url.delete_suffix("/"), "#{url.delete_suffix("/")}/"].uniq
    end

    # Carry forward selected manual decisions, not extracted HTML values.
    # A different manual choice already made on the virtual Event requires
    # review. Preserve exact saved value/status/timestamps and provenance;
    # ordinary Statement save callbacks would claim a fresh extraction.
    def self.inherit_manual_choices!(legacy, webpage)
      old = legacy.statements.where(selected_individual: true, manual: true).includes(source: :property).to_a
      return if old.empty?
      current = webpage.statements.includes(source: :property).to_a
      property_key = ->(row) { [row.source.property_id, row.source.language.to_s] }
      old.group_by(&property_key).each do |key, choices|
        raise Hold, "Multiple original manual choices require review" unless choices.one?
        previous = choices.first
        group = current.select { |row| property_key.call(row) == key }
        protected_rows = group.select { |row| row.selected_individual? && row.manual? }
        if protected_rows.any? { |row| row.cache != previous.cache || (row.status != previous.status && ![row.status, previous.status].all? { |status| status.in?(Webpage::PUBLISHABLE_STATUSES) }) } || protected_rows.many?
          raise Hold, "Conflicting manual choices for Property #{previous.source.property_id}"
        end
        target = protected_rows.first || group.find { |row| row.source_id == previous.source_id }
        unless target
          id = Statement.insert_all!([previous.attributes.slice(*MANUAL_FIELDS).merge(
            "webpage_id" => webpage.id, "source_id" => previous.source_id, "selected_individual" => true, "manual" => true,
            "created_at" => Time.current, "updated_at" => Time.current)], returning: ["id"]).rows.sole.sole
          target = Statement.find(id)
        end
        target.update_columns(previous.attributes.slice(*MANUAL_FIELDS).merge(
          "selected_individual" => true, "manual" => true, "updated_at" => Time.current))
        Statement.where(id: group.map(&:id) - [target.id]).where(selected_individual: true)
          .update_all(selected_individual: false, updated_at: Time.current)
        webpage.archive_date = legacy.archive_date if previous.source.property.uri.to_s.match?(/startDate|endDate/)
      end
    end

    def self.record_issue(binding, message)
      binding&.update!(last_issue: message.to_s.first(500))
      Rails.logger.warn(event: "virtual_event.identity_hold", collection_id: binding&.collection_id,
        record_id: binding&.record_id, reason: message.to_s.first(500))
    end
    private_class_method :verify_export!, :assign_uri!, :canonical_variants, :inherit_manual_choices!, :record_issue
  end
end
