# frozen_string_literal: true

module EventLifecycle
  # Queuing order cannot serialize asynchronous workers. Check actual saved
  # evidence immediately before an active Event reaches the fetch pipeline.
  module RefreshGuard
    def self.call(webpage)
      return false unless webpage.website.exclude_past_events? && webpage.rdfs_class.name == "Event" &&
        !webpage.archived_event? && webpage.url.match?(/\Ahttps?:\/\//)
      assessment = Assessment.call(webpage: webpage)
      return false unless assessment.outcome == "excluded"
      run = StoredPageOperation.start!(website: webpage.website, mode: "apply", kind: "refresh_guard", webpage_ids: [webpage.id])
      StoredPageOperation.advance!(run.id)
      webpage.reload.archived_event?
    rescue Policy::Invalid, StoredPageOperation::Invalid
      false
    end
  end
end
