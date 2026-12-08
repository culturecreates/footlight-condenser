# frozen_string_literal: true

module EventLifecycle
  module Readiness
    def self.call(website)
      policy = Policy.for(website)
      languages = website.webpages.event_pages.public_source_urls.distinct.pluck(:language)
      languages = [website.default_language] if languages.empty?
      sources = ResourceLists::StrictPairingVerification.date_sources(website)
      errors = []
      errors << "Saved-document isolation is unavailable on this host" unless NoFetchSandbox.supported?
      languages.sort_by(&:to_s).each do |language|
        exact = sources.select { |source| source.language == language }
        eligible = exact.any? ? exact : sources.select { |source| source.language.blank? }
        if eligible.one?
          SavedDocumentEvaluator.expand(eligible.first.algorithm_value)
          policy.marker(language) if policy.configuration.fetch("mode") == "publisher_marker"
        else
          errors << "Exactly one selected #{language.to_s.upcase} Dates DSL is required"
        end
      end
      { configured: true, ready: errors.empty?, errors: errors, policy: policy }
    rescue Policy::Invalid, SavedDocumentEvaluator::Invalid, Dsl::LibraryExpander::Error => error
      { configured: false, ready: false, errors: [error.message], policy: nil }
    end
  end
end
