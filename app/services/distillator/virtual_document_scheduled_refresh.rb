# frozen_string_literal: true

require "securerandom"

module Distillator
  # One root owns the complete virtual inventory. Normal discovery Statements
  # and AddWebpages import retain their existing URI and selection contracts.
  class VirtualDocumentScheduledRefresh
    Result = Data.define(:snapshot, :page_ids, :errors)
    class ExtractionIssue < StandardError
      attr_reader :errors
      def initialize(errors)
        @errors = errors
        super("Virtual ResourceList extraction reported issues")
      end
    end

    def self.call(collection:, scheduled_at: nil, refresh_helper: ApplicationController.helpers)
      raise VirtualDocumentScheduling::Invalid, "Collection is not enabled" unless collection.scheduled_single_array?
      VirtualDocumentScheduling.supported!(collection.website)
      raise VirtualDocumentScheduling::Invalid, "Scheduled virtual collection is inactive" unless collection.website.operational_status == "active"
      started_at = Time.current.floor(6)
      acquired = VirtualDocumentAcquisition.call(collection: collection, attempt_key: SecureRandom.uuid,
        projection_revision: "identity-v1", complete: true)
      snapshot = acquired.snapshot
      VirtualDocumentStore.with_current_generation(collection: collection, generation_id: snapshot.id) do |locked|
        raise VirtualDocumentScheduling::Invalid, "Collection is not enabled" unless locked.scheduled_single_array?
        root = locked.resource_list
        errors = Statements::RefreshWebpageStatementsService.new(refresh_helper: refresh_helper).call(
          webpage: root, default_language: root.website.default_language, operational: true,
          scrape_options: { virtual_document_input: acquired.input })
        raise ExtractionIssue.new(errors) if errors.present?

        inventory = VirtualDocumentScheduling.verify_inventory!(locked, snapshot, started_at: started_at)
        AddWebpagesJob.new.import_verified_virtual!(collection: locked, generation_id: snapshot.id,
          expected_discovery: { website_id: locked.website_id, contents_digest: inventory.fetch(:contents_digest) })
        if scheduled_at
          observation = Monitoring::ResourceListRefresh.refreshed(root, scheduled_at: scheduled_at, started_at: started_at)
          Monitoring::ResourceListRefresh.imported(root, observation, contents_digest: inventory.fetch(:contents_digest),
            probe_archived: false) if observation
        end
        # Only current, present, operational Events. Existing URLs preserve
        # their identities; missing and archived pages remain review evidence.
        pages = locked.website.webpages.event_pages.active.where(url: inventory.fetch(:urls)).order(:id).pluck(:id)
        Result.new(snapshot: snapshot, page_ids: pages, errors: [])
      end
    rescue ExtractionIssue => error
      Result.new(snapshot: snapshot, page_ids: [], errors: error.errors)
    rescue VirtualDocumentGeneration::Invalid
      Result.new(snapshot: nil, page_ids: [], errors: ["Virtual collection acquisition or generation could not be verified"])
    rescue VirtualDocumentScheduling::Invalid, AddWebpagesJob::InvalidResourceListError
      Result.new(snapshot: nil, page_ids: [], errors: ["Virtual collection inventory could not be verified"])
    end
  end
end
