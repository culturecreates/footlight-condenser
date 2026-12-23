# frozen_string_literal: true

require "uri"

module Distillator
  class VirtualDocumentCollection < ApplicationRecord
    self.table_name = "distillator_virtual_document_collections"

    belongs_to :website
    belongs_to :resource_list, class_name: "Webpage"
    has_many :generations, class_name: "Distillator::VirtualDocumentSnapshot", foreign_key: :collection_id
    has_many :bodies, class_name: "Distillator::VirtualDocumentBody", foreign_key: :collection_id
    has_many :event_identities, class_name: "Distillator::VirtualEventIdentity", foreign_key: :collection_id

    attr_readonly :website_id, :resource_list_id, :source_url, :id_key

    validates :source_url, :id_key, presence: true
    validates :resource_list_id, uniqueness: true
    validate :validate_root_identity
    validate :validate_scheduled_mode, if: :scheduled_single_array?
    validate :validate_canonical_identity_settings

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

    def canonical_identity?
      canonical_head_template.present?
    end

    def member_pages
      website.webpages.event_pages.where("webpages.url LIKE ?", "#{Webpage.sanitize_sql_like(source_url)}#%")
    end

    # Explicit opt-in for an already acquired but never published JSON
    # population. Do not silently rekey a previously published virtual Event.
    # Called inside the root configuration transaction.
    def configure_canonical_identity!(head_template:, path_prefix:, adopt_existing: false)
      with_lock do
        if canonical_identity?
          return if [canonical_head_template, canonical_path_prefix] == [head_template, path_prefix]
          raise ArgumentError, "Canonical identity settings are fixed; pause the collection for review"
        end
        VirtualCanonicalHead.validate_settings!(source_url: source_url, template: head_template, path_prefix: path_prefix)
        members = member_pages
        if members.exists? && (!adopt_existing || Rails.env.production? || Publication.where(website_id: website_id).where("created_at >= ?", created_at).exists?)
          raise ArgumentError, "Existing virtual identities require explicit unpublished-population adoption; publication evidence requires separate review"
        end
        @configuring_canonical_identity = true
        update!(canonical_head_template: head_template, canonical_path_prefix: path_prefix)
        members.update_all(virtual_canonical_identity_pending: true, updated_at: Time.current)
      ensure
        @configuring_canonical_identity = false
      end
    end

    private

    def validate_canonical_identity_settings
      if !canonical_identity? && canonical_path_prefix.blank?
        if persisted? && canonical_head_template_in_database.present?
          errors.add(:base, "Canonical identity settings cannot be removed")
        end
        return
      end
      VirtualCanonicalHead.validate_settings!(source_url: source_url, template: canonical_head_template, path_prefix: canonical_path_prefix)
      if (will_save_change_to_canonical_head_template? || will_save_change_to_canonical_path_prefix?) &&
          !@configuring_canonical_identity
        errors.add(:base, "Configure canonical identity through the collection identity operation")
      end
    rescue VirtualCanonicalHead::Invalid => error
      errors.add(:base, error.message)
    end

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
