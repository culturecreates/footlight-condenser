# frozen_string_literal: true

module Distillator
  # A committed generation is immutable and may be used by a task even after
  # a newer generation has been activated. Manifest entries name deduplicated
  # bodies by hash strictly within the same collection.
  class VirtualDocumentSnapshot < ApplicationRecord
    self.table_name = "distillator_virtual_document_generations"

    belongs_to :collection, class_name: "Distillator::VirtualDocumentCollection"
    attr_readonly :collection_id, :attempt_key, :projection_revision, :raw_sha256, :collection_sha256,
      :verified_at, :manifest, :inventory_changes

    validates :attempt_key, :projection_revision, :verified_at, presence: true
    validates :raw_sha256, :collection_sha256, format: { with: /\A[0-9a-f]{64}\z/ }

    def present_ids
      manifest.select { |_, entry| entry.fetch("present") == true }.keys.sort
    end

    def missing_ids
      manifest.keys.sort - present_ids
    end
  end
end
