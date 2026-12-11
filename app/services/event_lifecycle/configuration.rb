# frozen_string_literal: true

module EventLifecycle
  # Independent from ResourceList capture/configuration. Only the saved-page
  # operation's policy and actual Dates DSL dependencies define this snapshot.
  module Configuration
    def self.snapshot(website)
      policy = Policy.for(website)
      sources = ResourceLists::StrictPairingVerification.date_sources(website).sort_by(&:id).map do |source|
        { id: source.id, language: source.language, selected: source.selected, algorithm: source.algorithm_value,
          property: source.property.attributes, expanded: SavedDocumentEvaluator.expand(source.algorithm_value) }
      end
      { version: 1, website: website.attributes.slice("id", "seedurl", "test_copy_of_website_id", "default_language", "exclude_past_events"),
        policy_digest: policy.digest, implementation_digest: Evidence.implementation_digest, date_sources: sources }.deep_stringify_keys
    end

    def self.digest(snapshot)
      Digest::SHA256.hexdigest(JSON.generate(canonical(snapshot)))
    end

    def self.canonical(value)
      case value
      when Hash then value.keys.sort.to_h { |key| [key, canonical(value.fetch(key))] }
      when Array then value.map { |item| canonical(item) }
      else value
      end
    end
    private_class_method :canonical
  end
end
