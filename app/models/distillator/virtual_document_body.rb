# frozen_string_literal: true

module Distillator
  class VirtualDocumentBody < ApplicationRecord
    self.table_name = "distillator_virtual_document_bodies"

    belongs_to :collection, class_name: "Distillator::VirtualDocumentCollection"
    attr_readonly :collection_id, :sha256, :body
    validates :sha256, format: { with: /\A[0-9a-f]{64}\z/ }
    validates :body, presence: true
  end
end
