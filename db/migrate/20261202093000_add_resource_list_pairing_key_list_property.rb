# frozen_string_literal: true

class AddResourceListPairingKeyListProperty < ActiveRecord::Migration[8.0]
  def up
    list_class = RdfsClass.find_by!(name: "ResourceList")
    Property.find_or_create_by!(rdfs_class: list_class, label: "Pairing Key List") do |property|
      # Internal extraction metadata, not a new RDF statement predicate.
      property.uri = nil
    end
  end

  def down
    list_class = RdfsClass.find_by(name: "ResourceList")
    return unless list_class

    Property.where(rdfs_class: list_class, label: "Pairing Key List").find_each do |property|
      property.destroy! unless property.sources.exists?
    end
  end
end
