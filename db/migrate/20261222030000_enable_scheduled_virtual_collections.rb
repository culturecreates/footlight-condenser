# frozen_string_literal: true

class EnableScheduledVirtualCollections < ActiveRecord::Migration[8.0]
  def change
    # Explicit operator assertion: this endpoint returns one complete,
    # unpaginated array. A successful HTTP response alone is insufficient.
    add_column :distillator_virtual_document_collections, :scheduled_single_array, :boolean, default: false, null: false
  end
end
