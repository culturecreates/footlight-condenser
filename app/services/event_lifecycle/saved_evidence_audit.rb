# frozen_string_literal: true

module EventLifecycle
  # Stream assessments without writing Events, Statements, cache, ResourceLists
  # or job queues. The CLI also enforces a read-only Condenser transaction.
  class SavedEvidenceAudit
    def self.call(website:, as_of: Time.current, webpage_ids: nil, allow_new_observations: false)
      raise ArgumentError, "Invalid saved-evidence reference time" unless
        (as_of.is_a?(Time) || as_of.is_a?(ActiveSupport::TimeWithZone)) && as_of <= Time.current + 1.second
      policy = Policy.for(website)
      scope = website.webpages.event_pages.public_source_urls.order(:id)
      if webpage_ids
        raise ArgumentError, "Candidate IDs must be distinct positive integers" unless webpage_ids.is_a?(Array) &&
          webpage_ids.all? { |id| id.is_a?(Integer) && id.positive? } && webpage_ids.uniq == webpage_ids
        raise ArgumentError, "Candidate IDs include missing or out-of-scope Events" unless scope.where(id: webpage_ids).count == webpage_ids.size
        scope = scope.where(id: webpage_ids)
      end
      counts = %w[excluded retained held unavailable].index_with { 0 }
      providers, keys = Hash.new(0), Hash.new(0)
      probes = {}
      examined = previously_archived = 0
      scope.each do |page|
        assessment = Assessment.call(webpage: page, as_of: as_of, probes: probes, allow_new_observations: allow_new_observations)
        archive_date = page.attribute_in_database("archive_date")
        previously_archived += 1 if archive_date && archive_date <= as_of
        examined += 1
        counts[assessment.outcome] += 1
        fetch = assessment.evidence.with_indifferent_access[:fetch] || {}
        providers[fetch[:provider] || "unavailable"] += 1
        keys[fetch[:lookup_key_kind] || "unavailable"] += 1
        yield({ mode: "dry_run", applied: false, webpage_id: page.id, url: page.url, language: page.language, rdf_uri: page.rdf_uri,
          archive_date: archive_date&.iso8601(6), dates: assessment.dates, classification: assessment.outcome,
          reason: assessment.reason, resource_list_member: nil, inventory_scope: "stored_pages_no_absence_inference",
          evidence: assessment.evidence }) if block_given?
      end
      { mode: "dry_run", applied: false, website_id: website.id, source_website_id: website.test_copy_of_website_id,
        reference_time: as_of.iso8601(6), reference_time_mode: allow_new_observations ? "live" : "frozen", policy_digest: policy.digest, implementation_digest: Evidence.implementation_digest,
        examined: examined, classifications: counts, providers: providers, lookup_keys: keys,
        previously_archived: previously_archived, inventory_scope: "stored_pages_no_absence_inference" }
    end
  end
end
