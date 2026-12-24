# frozen_string_literal: true

require "addressable/uri"
require "digest"
require "time"

module Distillator
  # A trusted in-process input, never a job parameter or a fetched cache row.
  class VirtualDocumentInput
    Invalid = VirtualDocumentGeneration::Invalid
    attr_reader :url, :source_url, :body, :public_url

    def self.url_for(collection, record_id)
      "#{collection.source_url}##{Addressable::URI.encode_component(record_id.to_s, Addressable::URI::CharacterClasses::UNRESERVED)}"
    end

    def self.for_event!(collection:, generation_id:, webpage:)
      unless webpage.persisted? && webpage.website_id == collection.website_id && webpage.rdfs_class&.name == "Event" &&
          webpage.url.to_s.start_with?("#{collection.source_url}#")
        raise Invalid, "Webpage is not an Event of this virtual collection"
      end
      id = Addressable::URI.unencode_component(webpage.url.delete_prefix("#{collection.source_url}#"))
      raise Invalid, "Noncanonical virtual Event URL" unless url_for(collection, id) == webpage.url
      doc = VirtualDocumentStore.current_document(collection: collection, generation_id: generation_id, record_id: id)
      raise Invalid, "Event is absent from the pinned collection generation" unless doc

      provenance = {
        identity: Digest::SHA256.hexdigest(webpage.url), fingerprint: doc.sha256, result: "ok", usage: "derived",
        backend: "virtual_document", source_fetched_at: doc.verified_at.iso8601(6),
        source_timestamp_basis: "virtual_collection_verification", virtual_collection_id: collection.id,
        virtual_generation_id: generation_id.to_i, virtual_record_id: id,
        virtual_changed_at: doc.changed_at.iso8601(6)
      }
      # Public navigation is independent of the pinned JSON body. Only use a
      # confirmed binding for this record and representation; never guess a URL.
      identity = collection.event_identities.find_by(record_id: id, webpage_id: webpage.id) if collection.canonical_identity?
      public_url = identity&.canonical_url
      if public_url.present?
        provenance.merge!(virtual_canonical_url: public_url, virtual_identity_resolution_method: identity.resolution_method,
          virtual_identity_resolved_at: identity.resolved_at&.utc&.iso8601(6))
      end
      new(url: webpage.url, source_url: collection.source_url, public_url: public_url, response: {
        status: :ok, body: doc.body, fetch_provenance: provenance,
        wringer: { backend: "virtual_document", source_fetched_at: provenance[:source_fetched_at],
          source_timestamp_basis: provenance[:source_timestamp_basis] }
      })
    end

    def self.for_collection!(collection:, snapshot:, response:)
      unless snapshot.collection_id == collection.id && response[:body].is_a?(String) &&
          snapshot.raw_sha256 == Digest::SHA256.hexdigest(response[:body])
        raise Invalid, "Physical input does not match its collection generation"
      end
      provenance = Statements::FetchProvenance.document(collection.source_url, response).merge(
        virtual_collection_id: collection.id, virtual_generation_id: snapshot.id)
      new(url: collection.source_url, source_url: collection.source_url,
        response: response.merge(fetch_provenance: provenance))
    end

    def initialize(url:, source_url:, response:, public_url: nil)
      @url = url.dup.freeze
      @source_url = source_url.dup.freeze
      @public_url = public_url&.dup&.freeze
      @body = response.fetch(:body).dup.freeze
      @response = response.deep_dup
      freeze
    end
    private_class_method :new

    def response
      @response.deep_dup
    end

    def protected_url?(candidate)
      candidate == source_url || candidate.to_s.start_with?("#{source_url}#")
    end
  end
end
