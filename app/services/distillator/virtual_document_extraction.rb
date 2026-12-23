# frozen_string_literal: true

module Distillator
  # Explicit QA/operator entry point. Existing Statement selection, conversion,
  # manual values and optional failure semantics remain authoritative.
  class VirtualDocumentExtraction
    def self.call(webpage:, collection:, generation_id:, refresh_helper: ApplicationController.helpers, require_scheduled: false)
      VirtualDocumentStore.with_current_generation(collection: collection, generation_id: generation_id) do |locked|
        if require_scheduled && !locked.scheduled_single_array?
          raise VirtualDocumentGeneration::Invalid, "Virtual JSON collection is paused"
        end
        webpage.lock!
        raise VirtualDocumentGeneration::Invalid, "Archived or inactive Event" if
          webpage.archived_event? || webpage.website.operational_status != "active"
        input = VirtualDocumentInput.for_event!(collection: locked, generation_id: generation_id, webpage: webpage)
        Statements::RefreshWebpageStatementsService.new(refresh_helper: refresh_helper).call(webpage: webpage,
          default_language: webpage.website.default_language, operational: true,
          scrape_options: { virtual_document_input: input })
      end
    end
  end
end
