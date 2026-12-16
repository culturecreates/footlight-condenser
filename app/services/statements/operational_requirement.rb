# frozen_string_literal: true

module Statements
  # The required-field contract is defined by Event publishability, not
  # selection alone. ResourceList discovery and non-Event requirements keep
  # their existing strict processing rules.
  module OperationalRequirement
    def self.optional?(webpage, source)
      return false unless webpage.rdfs_class.name == "Event"

      property = source.property
      return true unless property.rdfs_class_id == webpage.rdfs_class_id &&
        Events::ResourcePublishability::REQUIRED_LABELS.include?(property.label)

      # Location and VirtualLocation are alternative requirements. A missing
      # or failed alternative cannot veto an already usable other alternative.
      return false unless Events::ResourcePublishability::LOCATION_LABELS.include?(property.label)
      return false if webpage.resource_list_identity_pending? || webpage.rdf_uri.blank?

      alternative = (Events::ResourcePublishability::LOCATION_LABELS - [property.label]).sole
      Events::ResourcePublishability.new(Webpage.event_pages.where(website_id: webpage.website_id, rdf_uri: webpage.rdf_uri))
        .usable_location_alternative?(alternative)
    end
  end
end
