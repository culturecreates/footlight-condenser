# frozen_string_literal: true

module Distillator
  module VirtualDocumentScheduling
    Invalid = Class.new(ArgumentError)

    def self.collections_for(website_id)
      VirtualDocumentCollection.where(website_id: website_id, scheduled_single_array: true).to_a
    end

    # Registration reserves the namespace even when scheduled refresh is paused.
    def self.registered_collections_for(website_id)
      VirtualDocumentCollection.where(website_id: website_id).to_a
    end

    def self.root_for(page)
      VirtualDocumentCollection.find_by(resource_list_id: page.id)
    end

    # Reserve the entire fragment namespace, including absent/malformed IDs.
    # They must never fall back to separate physical downloads.
    def self.member_for(page, collections: nil)
      collections ||= registered_collections_for(page.website_id)
      return if collections.empty? || page.rdfs_class&.name != "Event"

      collections.find { |collection| collection.website_id == page.website_id && page.url.to_s.start_with?("#{collection.source_url}#") }
    end

    def self.supported!(website)
      if website.coordinated_resource_list_refresh? || website.strict_pairing_verification?
        raise Invalid, "Scheduled virtual collections require ordinary non-coordinated discovery"
      end
    end

    def self.verify_inventory!(collection, snapshot, started_at: nil)
      supported!(collection.website)
      root = collection.resource_list
      inventory = TransitionEventInventory.new(as_of: Time.current).snapshot_for(root)
      expected = snapshot.present_ids.map { |id| VirtualDocumentInput.url_for(collection, id) }
      unless inventory[:status] == "event" && expected.present? &&
          inventory[:urls].sort == expected.sort && inventory[:rdf_uris].uniq.size == expected.size &&
          Time.iso8601(inventory.fetch(:refreshed_at)) >= [started_at, snapshot.created_at, snapshot.verified_at].compact.max
        raise Invalid, "Virtual collection inventory could not be verified"
      end
      inventory
    end
  end
end
