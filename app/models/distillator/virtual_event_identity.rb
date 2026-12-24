# frozen_string_literal: true

module Distillator
  # Independent of document generations: disappearance, content changes and
  # reappearance never grant authority to remint a publisher record.
  class VirtualEventIdentity < ApplicationRecord
    self.table_name = "distillator_virtual_event_identities"

    belongs_to :collection, class_name: "Distillator::VirtualDocumentCollection"
    belongs_to :website
    belongs_to :webpage, optional: true
    belongs_to :legacy_webpage, class_name: "Webpage", optional: true

    attr_readonly :collection_id, :website_id, :record_id
    validates :record_id, presence: true
    validate :preserve_identity
    validate :same_website

    private

    def preserve_identity
      %w[canonical_url rdf_uri].each do |field|
        if persisted? && attribute_in_database(field).present? && will_save_change_to_attribute?(field)
          errors.add(field, "cannot replace a resolved identity")
        end
      end
    end

    def same_website
      unless collection&.website_id == website_id && [webpage, legacy_webpage].compact.all? { |page| page.website_id == website_id }
        errors.add(:base, "Identity and its representations must belong to the collection Website")
      end
    end
  end
end
