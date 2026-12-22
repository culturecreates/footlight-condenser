# frozen_string_literal: true

require "uri"

module Distillator
  class VirtualDocumentCollection < ApplicationRecord
    self.table_name = "distillator_virtual_document_collections"

    belongs_to :website
    belongs_to :resource_list, class_name: "Webpage"
    has_many :generations, class_name: "Distillator::VirtualDocumentSnapshot", foreign_key: :collection_id
    has_many :bodies, class_name: "Distillator::VirtualDocumentBody", foreign_key: :collection_id

    attr_readonly :website_id, :resource_list_id, :source_url, :id_key

    validates :source_url, :id_key, presence: true
    validates :resource_list_id, uniqueness: true
    validate :validate_root_identity
    validate :validate_scheduled_mode, if: :scheduled_single_array?

    def collection_key
      "virtual-collection:#{id}"
    end

    def root_matches?(root)
      root&.persisted? && root.id == resource_list_id && root.website_id == website_id &&
        root.rdfs_class&.name == "ResourceList" && root.url == source_url &&
        root.discovery_target_website_id.nil?
    end

    def latest_generation
      generations.order(id: :desc).first
    end

    private

    def validate_scheduled_mode
      return unless website
      VirtualDocumentScheduling.supported!(website)
    rescue VirtualDocumentScheduling::Invalid => error
      errors.add(:scheduled_single_array, error.message)
    end

    def validate_root_identity
      errors.add(:resource_list, "must be a ResourceList on the configured Website and URL, without a cross-site target") unless root_matches?(resource_list)
      uri = URI.parse(source_url.to_s)
      unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.fragment.nil?
        errors.add(:source_url, "must be a physical HTTP(S) URL without a fragment")
      end
    rescue URI::InvalidURIError
      errors.add(:source_url, "is invalid")
    end
  end
end
