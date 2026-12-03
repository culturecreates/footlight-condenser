# frozen_string_literal: true

module ResourceLists
  # Live, non-importing acceptance check for the existing Danse Danse QA copy.
  # Fetches fresh calendar/event evidence but never changes Website settings,
  # Statements, Event Webpages, pairing decisions, or scheduled jobs.
  #
  # This checks live evidence. The destructive FR -> EN/FR -> FR -> EN/FR
  # lifecycle belongs to the isolated Rails regression, not an operator DB.
  class DanseDanseQaAcceptance
    MAX_EVENT_PAGES = 60
    Result = Data.define(:status, :counts, :errors, :pairs, :snapshot_digest) do
      def passed? = status == "passed"

      def to_h
        { status: status, counts: counts, errors: errors, pairs: pairs, snapshot_digest: snapshot_digest }
      end
    end

    def self.call(website:, discovery: DynamicDiscovery, dates_probe: EventDatesProbe)
      new(website: website, discovery: discovery, dates_probe: dates_probe).call
    end

    def initialize(website:, discovery:, dates_probe:)
      @website, @discovery, @dates_probe = website, discovery, dates_probe
    end

    def call
      raise ArgumentError, "Danse Danse QA copy only" unless DanseDanseKeyedPreview.eligible?(@website)

      errors = []
      unless @website.coordinated_resource_list_refresh? &&
          @website.resource_list_language_mode == "bilingual" && @website.auto_pair_events?
        errors << "Save the complete bilingual collection plan and enable EN/FR automatic pairing first"
        return result("blocked", errors: errors)
      end

      plan = DynamicDiscoveryPlan.parse(website: @website, raw: @website.resource_list_refresh_plan)
      unless plan.pages.map(&:language).uniq.sort == %w[en fr]
        errors << "Expected both EN and FR ResourceLists in the active collection"
        return result("blocked", errors: errors)
      end

      snapshot = @discovery.call(website: @website, plan: plan, fetch_mode: :internal)
      unless snapshot.status == "complete_capture"
        return result("blocked", errors: ["Dynamic collection did not prove completeness", *snapshot.errors],
          counts: { discovered: snapshot.candidates.size }, digest: snapshot.digest)
      end
      candidates = snapshot.candidates
      if candidates.empty? || candidates.size > MAX_EVENT_PAGES
        return result("blocked", errors: ["Expected 1..#{MAX_EVENT_PAGES} discovered Event URLs; got #{candidates.size}"],
          counts: { discovered: candidates.size }, digest: snapshot.digest)
      end

      # Equal proposed RDF identities, not list positions or title similarity,
      # determine which EN/FR pages may form an event.
      pairs = []
      candidates.group_by { |candidate| canonical(candidate.proposed_rdf_uri) }.each do |identity, group|
        if group.size != 2 || group.map(&:language).sort != %w[en fr]
          errors << "Incomplete or ambiguous bilingual identity: #{identity}"
          next
        end

        existing = @website.webpages.event_pages.where(url: group.map(&:discovered_url)).to_a
        existing.each do |page|
          matching = group.find { |candidate| candidate.discovered_url == page.url }
          errors << "Existing Event language differs: #{page.url}" if page.language != matching&.language
        end
        stored_uris = existing.map { |page| canonical(page.rdf_uri) }.uniq
        errors << "Existing counterparts disagree on RDF identity: #{identity}" if stored_uris.size > 1
        if existing.one? && stored_uris.first != identity
          errors << "New counterpart would reassign an existing RDF identity: #{identity}"
        end

        dates = {}
        group.each do |candidate|
          begin
            evidence = @dates_probe.call(website: @website, candidate: candidate)
            if evidence.status != "dated" || evidence.dates.blank?
              errors << "#{candidate.language.upcase} has no independently verified Dates: #{candidate.discovered_url}"
            else
              dates[candidate.language] = evidence.dates
            end
          rescue StandardError => error
            errors << "#{candidate.language.upcase} Dates unavailable for #{candidate.discovered_url} (#{error.class})"
          end
        end
        errors << "Independent EN/FR Dates differ for #{identity}" if
          dates.size == 2 && dates.fetch("en") != dates.fetch("fr")
        pairs << { identity: identity, en: group.find { |candidate| candidate.language == "en" }.discovered_url,
          fr: group.find { |candidate| candidate.language == "fr" }.discovered_url,
          existing_webpages: existing.size, dates_agree: dates.size == 2 && dates.fetch("en") == dates.fetch("fr") }
      end

      counts = { discovered: candidates.size, pairs: pairs.size,
        existing_webpages: pairs.sum { |pair| pair.fetch(:existing_webpages) },
        agreed_dates: pairs.count { |pair| pair.fetch(:dates_agree) } }
      result(errors.empty? ? "passed" : "needs_review", errors: errors, counts: counts,
        pairs: pairs, digest: snapshot.digest)
    rescue DynamicDiscoveryPlan::Invalid => error
      result("blocked", errors: [error.message])
    end

    private

    def canonical(uri)
      uri.to_s.sub(/\Afootlight:/, "http://kg.footlight.io/resource/")
    end

    def result(status, errors:, counts: {}, pairs: [], digest: nil)
      Result.new(status: status, errors: errors, counts: counts, pairs: pairs, snapshot_digest: digest)
    end
  end
end
