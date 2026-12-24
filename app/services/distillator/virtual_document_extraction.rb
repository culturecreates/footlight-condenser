# frozen_string_literal: true

module Distillator
  # Explicit QA/operator entry point. Existing Statement selection, conversion,
  # manual values and optional failure semantics remain authoritative.
  class VirtualDocumentExtraction
    def self.call(webpage:, collection:, generation_id:, refresh_helper: ApplicationController.helpers, require_scheduled: false)
      # Commit HEAD evidence independently of extraction. A later Source
      # exception must not erase a confirmed publisher identity.
      binding = if collection.canonical_identity?
        VirtualDocumentStore.with_current_generation(collection: collection, generation_id: generation_id) do |locked|
          validate_member!(webpage, locked, generation_id, require_scheduled)
          id = Addressable::URI.unencode_component(webpage.url.delete_prefix("#{locked.source_url}#"))
          VirtualEventIdentityResolution.resolve!(collection: locked, webpage: webpage, record_id: id)
        end
      end
      VirtualDocumentStore.with_current_generation(collection: collection, generation_id: generation_id) do |locked|
        input = validate_member!(webpage, locked, generation_id, require_scheduled)
        errors = Statements::RefreshWebpageStatementsService.new(refresh_helper: refresh_helper).call(webpage: webpage,
          default_language: webpage.website.default_language, operational: true,
          scrape_options: { virtual_document_input: input })
        if locked.canonical_identity?
          if binding
            issue = VirtualEventIdentityResolution.activate!(binding: binding.reload, webpage: webpage)
            errors << issue if issue
          else
            errors << "Canonical Event identity is unresolved; record retained for review"
          end
        end
        errors
      end
    end

    def self.validate_member!(webpage, locked, generation_id, require_scheduled)
      if require_scheduled && !locked.scheduled_single_array?
        raise VirtualDocumentGeneration::Invalid, "Virtual JSON collection is paused"
      end
      webpage.lock!
      raise VirtualDocumentGeneration::Invalid, "Archived or inactive Event" if
        webpage.archived_event? || webpage.website.operational_status != "active"
      VirtualDocumentInput.for_event!(collection: locked, generation_id: generation_id, webpage: webpage)
    end
    private_class_method :validate_member!
  end
end
