# frozen_string_literal: true

module EventLifecycle
  # One saved-evidence decision. No writes, acquisition, reconciliation or
  # publication. Dry-run and later application consume this same assessment.
  class Assessment
    Result = Data.define(:outcome, :reason, :dates, :evidence)

    def self.call(webpage:, as_of: Time.current, probes: {}, allow_new_observations: true)
      new(webpage: webpage, as_of: as_of, probes: probes, allow_new_observations: allow_new_observations).call
    end

    def initialize(webpage:, as_of:, probes:, allow_new_observations:)
      @page, @website, @as_of, @probes, @allow_new_observations = webpage, webpage.website, as_of, probes, allow_new_observations
    end

    def call
      primary = probe(@page)
      evidence = primary.evidence.deep_stringify_keys
      evidence["identity"] = { "webpage_id" => @page.id, "rdf_uri" => @page.rdf_uri, "language" => @page.language,
        "pending" => @page.resource_list_identity_pending? }
      @dates = primary.dates
      @evidence = evidence
      decision = evidence.dig("lifecycle", "decision")
      return result("held", "classification_missing") unless %w[exclude retain hold].include?(decision)
      return result("held", evidence.dig("lifecycle", "reason")) if decision == "hold"
      return result("held", "identity_pending") if @page.resource_list_identity_pending?
      return result("held", "identity_missing") if @page.rdf_uri.blank?
      owners = @website.webpages.event_pages.where(url: @page.url).distinct.pluck(:rdf_uri)
      return result("held", "url_identity_conflict") unless owners == [@page.rdf_uri]

      pages = @website.webpages.event_pages.where(rdf_uri: @page.rdf_uri).includes(:website).order(:id).to_a
      extracted = { @page.id => primary }
      @evidence["counterpart_evidence"] = []
      pages.select { |page| page.id != @page.id && page.url.match?(/\Ahttps?:\/\//) }.each do |page|
        begin
          counterpart = probe(page)
          extracted[page.id] = counterpart
          @evidence["counterpart_evidence"] << { "webpage_id" => page.id, "url" => page.url,
            "rdf_uri" => page.rdf_uri, "status" => counterpart.status, "dates" => counterpart.dates, "evidence" => counterpart.evidence }
          return result("held", "counterpart_identity_pending") if page.resource_list_identity_pending?
          other = counterpart.evidence.with_indifferent_access.dig(:lifecycle, :decision)
          return result("held", "established_counterpart_lifecycle_disagrees") unless other == decision
        rescue ResourceLists::CachedEventDatesProbe::Invalid => error
          @evidence["counterpart_evidence"] << { "webpage_id" => page.id, "status" => "unavailable", "evidence" => error.evidence }
          return result("held", "established_counterpart_evidence_unavailable")
        end
      end
      rows = Statement.joins(source: :property).where(webpage_id: pages.map(&:id), selected_individual: true,
        properties: { label: "Dates" }).order(:id).pluck(:id, :webpage_id, :source_id, :manual, :status, :cache)
      @evidence["protected_date_statements"] = rows.map do |id, page_id, source_id, manual, status, cache|
        { id: id, webpage_id: page_id, source_id: source_id, manual: manual, status: status, cache: cache }
      end
      rows.each do |_id, page_id, _source_id, manual, status, cache|
        next unless manual
        parsed = ResourceLists::SavedEventDates.parse(cache)
        return result("held", "reviewed_dates_unverified") unless parsed && status.in?(%w[ok updated])
        observed = extracted[page_id]
        return result("held", "reviewed_dates_conflict") unless observed && parsed[:date_values].sort == observed.dates.sort
      end
      if decision == "exclude"
        reason = ResourceLists::HistoricalExclusion.protection_reason(website: @website, url: @page.url, at: @as_of)
        return result("held", reason) if reason
      end
      result(decision == "exclude" ? "excluded" : "retained", evidence.dig("lifecycle", "reason"))
    rescue ResourceLists::CachedEventDatesProbe::Invalid => error
      Result.new(outcome: "unavailable", reason: error.message, dates: [], evidence: error.evidence.deep_stringify_keys)
    end

    private

    def probe(page)
      key = [@website.id, page.id, page.url, page.language]
      @probes[key] ||= ResourceLists::CachedEventDatesProbe.call(website: @website,
        candidate: ResourceLists::DiscoverySnapshot::Candidate.new(language: page.language, discovered_url: page.url,
          fetch_url: page.url, identity_url: nil, proposed_rdf_uri: page.rdf_uri, context: {}, observations: []), as_of: @as_of,
        allow_new_observations: @allow_new_observations)
    end

    def result(outcome, reason)
      Result.new(outcome: outcome, reason: reason, dates: @dates, evidence: @evidence)
    end
  end
end
