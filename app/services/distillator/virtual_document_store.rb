# frozen_string_literal: true

require "digest"
require "time"

module Distillator
  # Explicit persistence boundary only: no network, Webpage/Statement writes,
  # task admission or authorization to publish. Completeness and acquisition
  # identity must come from the trusted caller, not from a JSON response.
  class VirtualDocumentStore
    Invalid = VirtualDocumentGeneration::Invalid
    Conflict = Class.new(Invalid)
    Stale = Class.new(Conflict)

    def self.activate!(collection:, snapshot_json:, verified_at:, complete:, attempt_key:, projection_revision:,
                       allow_empty: false, preprocess: nil, project: nil)
      raise Invalid, "Collection completeness has not been established" unless complete == true
      raise Invalid, "Expected JSON snapshot bytes" unless snapshot_json.is_a?(String)
      raise Invalid, "Missing verification timestamp" unless verified_at.is_a?(Time)
      unless [attempt_key, projection_revision].all? { |value| value.is_a?(String) && !value.strip.empty? && value.bytesize <= 200 }
        raise Invalid, "Missing or invalid acquisition attempt/projection identity"
      end
      # PostgreSQL timestamps retain microseconds, not Ruby nanoseconds.
      verified_at = Time.at(verified_at.to_i, verified_at.usec, :microsecond).utc
      snapshot_json = snapshot_json.dup.freeze
      raw_sha256 = Digest::SHA256.hexdigest(snapshot_json)

      with_collection_lock(collection) do |locked|
        latest = locked.latest_generation
        replay = locked.generations.find_by(attempt_key: attempt_key)
        if replay
          unless replay.raw_sha256 == raw_sha256 && replay.verified_at == verified_at &&
              replay.projection_revision == projection_revision
            raise Conflict, "Conflicting generation for the same acquisition attempt"
          end
          raise Stale, "Acquisition attempt has been superseded" unless latest.id == replay.id
          raise Invalid, "Empty collection requires explicit verification" if replay.present_ids.empty? && allow_empty != true
          previous_for(locked, replay) # Verify retained bodies before reporting an idempotent result.
          next replay
        end
        if latest && verified_at <= latest.verified_at
          raise Stale, "A new attempt requires a newer collection verification"
        end

        generation = VirtualDocumentGeneration.new(snapshot_json: snapshot_json, collection_key: locked.collection_key,
          verified_at: verified_at, complete: complete, previous: previous_for(locked, latest),
          id_key: locked.id_key, allow_empty: allow_empty, preprocess: preprocess, project: project)
        persist_bodies!(locked, generation)
        present = generation.present_ids.to_h { |id| [id, true] }
        manifest = generation.documents.transform_values do |document|
          { "sha256" => document.sha256, "verified_at" => document.verified_at.iso8601(6),
            "changed_at" => document.changed_at.iso8601(6), "present" => present.key?(document.id) }
        end
        changes = %w[new_ids changed_ids unchanged_ids missing_ids reappeared_ids].to_h do |key|
          [key, generation.public_send(key)]
        end
        # Insertion is activation; no incomplete generation is ever visible.
        locked.generations.create!(attempt_key: attempt_key, projection_revision: projection_revision,
          raw_sha256: generation.raw_sha256, collection_sha256: generation.collection_sha256,
          verified_at: generation.verified_at, manifest: manifest, inventory_changes: changes)
      end
    end

    # Serializes explicit Statement writes against collection activation. Older
    # generations remain readable, but cannot overwrite current Statements.
    def self.with_current_generation(collection:, generation_id:)
      with_collection_lock(collection) do |locked|
        raise Stale, "Virtual generation is no longer current" unless locked.latest_generation&.id == generation_id
        yield locked
      end
    end

    def self.current_generation(collection:)
      with_collection_lock(collection) { |locked| locked.latest_generation }
    end

    # Do not fall back to a newer generation, another collection or a missing
    # record's retained body. The caller pins the expected generation ID.
    def self.current_document(collection:, generation_id:, record_id:)
      read_document(collection, generation_id, record_id, include_missing: false)
    end

    # Explicit diagnostic accessor. Its timestamps are last-good, not proof
    # of successful verification in the requested generation.
    def self.last_good_document(collection:, generation_id:, record_id:)
      read_document(collection, generation_id, record_id, include_missing: true)
    end

    def self.with_collection_lock(collection)
      raise Invalid, "Expected a persisted virtual collection" unless collection.is_a?(VirtualDocumentCollection) && collection.persisted?

      # Lock the ResourceList before its collection; reject URL/ownership
      # changes and cross-site targets. Use a savepoint even in an enclosing
      # transaction so a caller rescuing a failure cannot keep partial writes.
      VirtualDocumentCollection.transaction(requires_new: true) do
        root = Webpage.lock.find(collection.resource_list_id)
        locked = VirtualDocumentCollection.lock.find(collection.id)
        raise Conflict, "ResourceList identity or ownership changed" unless locked.root_matches?(root)

        yield locked
      end
    end

    def self.previous_for(collection, snapshot)
      return unless snapshot

      hashes = snapshot.manifest.values.map { |entry| entry.fetch("sha256") }.uniq
      bodies = collection.bodies.where(sha256: hashes).index_by(&:sha256)
      documents = snapshot.manifest.to_h do |id, entry|
        [id.freeze, restore_document(id, entry, bodies[entry.fetch("sha256")])]
      end.freeze
      VirtualDocumentGeneration::Previous.new(collection_key: collection.collection_key, id_key: collection.id_key,
        verified_at: snapshot.verified_at, documents: documents, missing_ids: snapshot.missing_ids.freeze).freeze
    end

    def self.persist_bodies!(collection, generation)
      docs = generation.documents.values
      existing = collection.bodies.where(sha256: docs.map(&:sha256).uniq).index_by(&:sha256)
      docs.each do |doc|
        saved = existing[doc.sha256]
        if saved
          raise Conflict, "Virtual document body checksum conflict" unless saved.body == doc.body
        else
          existing[doc.sha256] = collection.bodies.create!(sha256: doc.sha256, body: doc.body)
        end
      end
    end

    def self.read_document(collection, generation_id, record_id, include_missing:)
      with_collection_lock(collection) do |locked|
        snapshot = locked.generations.find(generation_id)
        id = record_id.to_s
        entry = snapshot.manifest[id]
        next unless entry && (entry.fetch("present") == true || include_missing)

        restore_document(id, entry, locked.bodies.find_by(sha256: entry.fetch("sha256")))
      end
    end

    def self.restore_document(id, entry, saved)
      sha256 = entry.fetch("sha256")
      unless saved && saved.sha256 == sha256 && Digest::SHA256.hexdigest(saved.body) == sha256
        raise Conflict, "Missing or corrupt virtual document body"
      end

      VirtualDocumentGeneration::Document.new(id: id.dup.freeze, body: saved.body.dup.freeze, sha256: sha256.dup.freeze,
        verified_at: Time.iso8601(entry.fetch("verified_at")).freeze,
        changed_at: Time.iso8601(entry.fetch("changed_at")).freeze).freeze
    end

    private_class_method :with_collection_lock, :previous_for, :persist_bodies!, :read_document, :restore_document
  end
end
