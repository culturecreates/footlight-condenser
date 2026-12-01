# frozen_string_literal: true

module ResourceLists
  # The ordinary, explicitly configured write path. Diagnostic run IDs are never
  # admission tokens. Collect and vet a fresh whole manifest, then recheck it and
  # publish URL/URI Statements, exclusions and missing Webpages in one transaction.
  class CoordinatedRefresh
    Invalid = Class.new(StandardError)
    EXCLUSION_RETRY = 7.days
    MAX_PROBES_PER_JOB = 100
    PROBE_TIME_BUDGET = 3.minutes
    DatesPending = Class.new(StandardError)

    def self.call(website:, probe: EventDatesProbe, scheduled_at: nil, qa_pacer: nil)
      if qa_pacer && (!website.test_copy_of_website_id.present? || website.refresh_scheduled?)
        raise Invalid, "Paced QA refresh is restricted to an unscheduled website copy"
      end
      result = new(website: website, probe: probe, scheduled_at: scheduled_at, qa_pacer: qa_pacer).call
      # A paced QA run never spawns an unpaced follow-up worker. The operator
      # or a future checkpointed QA orchestrator must explicitly resume it.
      if result&.status == "awaiting_dates" && qa_pacer.nil?
        CoordinatedResourceListRefreshJob.set(wait: 5.seconds).perform_later(website.id, scheduled_at&.iso8601(6))
      end
      result
    end

    def initialize(website:, probe:, scheduled_at:, qa_pacer: nil)
      @website, @probe, @qa_pacer = website, probe, qa_pacer
      @scheduled_at = scheduled_at
      @probes, @excluded, @created, @held = {}, {}, [], {}
      @fresh_probe_count = 0
    end

    def call
      Website.with_connection do |connection|
        key = "hashtextextended(#{connection.quote("resource_list_refresh:#{@website.id}")}, 0)"
        acquired = connection.select_value("SELECT pg_try_advisory_lock(#{key})")
        return unless acquired
        begin
          execute
        ensure
          connection.select_value("SELECT pg_advisory_unlock(#{key})")
        end
      end
    end

    private

    def execute
      @website.reload
      raise Invalid, "Save a coordinated ResourceList refresh plan first" unless @website.coordinated_resource_list_refresh?
      # Possession of the session lock proves an earlier worker has stopped.
      @website.resource_list_refresh_runs.where(status: "running").update_all(status: "failed",
        completed_at: Time.current, error_message: "Worker interrupted before atomic import")
      @run = @website.resource_list_refresh_runs.create!
      @review_state = review_state
      @decisions = PairingReviewDecision.latest_for(@website)
      @plan = DynamicDiscoveryPlan.parse(website: @website, raw: @website.resource_list_refresh_plan)
      @snapshot = DynamicDiscovery.call(website: @website, plan: @plan, fetch_mode: nil, qa_pacer: @qa_pacer)
      @probe_started_at = Time.current
      @digest = @snapshot.to_h.fetch("configuration_digest")
      unless %w[complete_capture no_event_discovery].include?(@snapshot.status)
        raise Invalid, "Incomplete ResourceList collection: #{@snapshot.errors.join(', ')}"
      end
      candidates = vet_candidates
      validate_date_presence
      groups = import_groups(candidates)
      # All network/DSL work precedes the database transaction. No partially
      # refreshed selected list can be consumed by another importer.
      @website.with_lock do
        @plan.pages.sort_by(&:id).each(&:lock!)
        # Prevent selected Source/property/library updates between the final
        # digest check and publication. FK insertion checks also wait on the
        # locked owning Website rows, including linked ResourceList owners.
        owner_ids = ([@website.id] + @plan.pages.map(&:website_id)).uniq.sort
        Website.where(id: owner_ids).order(:id).lock.load
        Source.where(website_id: owner_ids).order(:id).lock.load
        Property.where(id: Source.where(website_id: owner_ids).select(:property_id)).order(:id).lock.load
        Website.connection.execute("LOCK TABLE dsl_library_entries, rdfs_classes IN SHARE MODE")
        DslLibraryEntry.order(:id).lock.load
        Statement.where(webpage_id: @plan.pages.map(&:id)).order(:id).lock.load
        raise Invalid, "ResourceList configuration changed during refresh" unless DiscoveryConfiguration.digest(@website) == @digest
        raise Invalid, "Pairing review changed during refresh" unless @review_state == review_state
        raise Invalid, "ResourceList capture expired during vetting" if @run.created_at < Time.current - DynamicDiscovery::MAX_SKEW
        validate_current_date_evidence!
        apply_exclusions
        groups.each { |group| import_group(group) }
        publish_lists
        @run.update!(status: @held.empty? ? "imported" : "imported_with_issues", completed_at: Time.current,
          details: { snapshot: @snapshot.to_h, created_webpage_ids: @created.map(&:id),
            excluded_urls: @excluded.keys, held_candidates: @held, date_evidence: @probes.transform_values(&:to_h) })
      end
      # Receipt commits before enqueue. A retry refresh also queues all current
      # candidates, recovering a crash between commit and enqueue idempotently.
      ids = @website.webpages.event_pages.active.where(url: candidates.map(&:discovered_url)).pluck(:id)
      ids.each { |id| RefreshWebpageJob.perform_later(id) }
      record_monitoring_success if @scheduled_at
      @run
    rescue DatesPending
      @run.update!(status: "awaiting_dates", completed_at: Time.current,
        details: { checked_count: (@probes.keys | @excluded.keys | @held.keys).size, total_count: @snapshot.candidates.size,
          configuration_digest: @digest, fresh_probe_count: @fresh_probe_count })
      @run
    rescue StandardError => error
      @run&.update!(status: "failed", completed_at: Time.current,
        error_message: Distillator::PhantomjsRedaction.new(nil).call("#{error.class}: #{error.message}").first(1000)) unless @run&.reload&.status.in?(%w[imported imported_with_issues])
      if @scheduled_at && @plan
        @plan.pages.each do |page|
          Monitoring::ResourceListRefresh.failed(page, scheduled_at: @scheduled_at, phase: :refresh, error: error)
        end
      end
      raise
    end

    def record_monitoring_success
      @plan.pages.each do |page|
        observation = Monitoring::ResourceListRefresh.refreshed(page, scheduled_at: @scheduled_at, started_at: @run.created_at)
        next unless observation
        snapshot = Distillator::TransitionEventInventory.new(as_of: Time.current).snapshot_for(page)
        Monitoring::ResourceListRefresh.imported(page, observation, contents_digest: snapshot[:contents_digest])
      end
    end

    def validate_current_date_evidence!
      rows = @website.resource_list_date_evidences.lock.to_a.index_by(&:url)
      @probes.each do |url, result|
        row = rows[url]
        raise Invalid, "Candidate Date evidence changed or expired" unless row&.current?(@digest) &&
          JSON.parse(JSON.generate(row.result.to_h)) == JSON.parse(JSON.generate(result.to_h))
      end
      @excluded.each do |_url, entry|
        next unless entry[:receipt]
        raise Invalid, "Past-event receipt changed during refresh" unless entry[:receipt].reload.current?(@digest)
      end
    end

    def vet_candidates
      exclusions = @website.resource_list_exclusions.index_by(&:url)
      saved_dates = @website.resource_list_date_evidences.index_by { |row| [row.url, row.language] }
      require_dates = @website.exclude_past_events? || @website.auto_pair_events?
      @snapshot.candidates.reject do |candidate|
        receipt = exclusions[candidate.discovered_url]
        if @website.exclude_past_events? && receipt&.current?(@digest)
          @excluded[candidate.discovered_url] = { candidate: candidate, receipt: receipt }
          next true
        end
        next false unless require_dates
        saved = saved_dates[[candidate.discovered_url, candidate.language]]
        links_current = !publisher_links_required? || saved&.evidence&.fetch("language_links", nil).is_a?(Hash)
        if saved&.current?(@digest) && links_current && !(receipt && receipt.retry_at <= Time.current && saved.checked_at <= receipt.checked_at)
          evidence = saved.result
        else
          raise DatesPending if probe_budget_exhausted?
          begin
            evidence = @probe.call(website: @website, candidate: candidate, **(@qa_pacer ? { qa_pacer: @qa_pacer } : {}))
          rescue QaFetchPacer::Stopped => error
            # A rate limit, denied access or QA request cap stops the entire
            # acceptance refresh before the ResourceList import transaction.
            raise Invalid, error.message
          rescue StandardError => error
            @held[candidate.discovered_url] = "Dates extraction unavailable (#{error.class.name})"
            @website.resource_list_date_evidences.find_or_initialize_by(url: candidate.discovered_url, language: candidate.language)
              .update!(configuration_digest: @digest, status: "unavailable", dates: [], checked_at: Time.current,
                evidence: { issue: @held.fetch(candidate.discovered_url) })
            @fresh_probe_count += 1
            next false
          end
          @fresh_probe_count += 1
          raise Invalid, "Unconfirmed Event Dates" unless %w[dated undated].include?(evidence.status)
          @website.resource_list_date_evidences.find_or_initialize_by(url: candidate.discovered_url, language: candidate.language)
            .update!(configuration_digest: @digest, status: evidence.status, dates: evidence.dates,
              evidence: evidence.evidence, checked_at: Time.current)
        end
        if evidence.status == "unavailable"
          @held[candidate.discovered_url] = evidence.evidence.with_indifferent_access[:issue] || "Dates extraction unavailable"
          next false
        end
        raise Invalid, "Unconfirmed Event Dates" unless %w[dated undated].include?(evidence.status)
        @probes[candidate.discovered_url] = evidence
        past = evidence.evidence.with_indifferent_access[:past_event]
        if @website.exclude_past_events? && past.present? && (evidence.dates.empty? ||
            evidence.dates.all? { |value| Date.iso8601(value[0, 10]) < Time.zone.today })
          @excluded[candidate.discovered_url] = { candidate: candidate, evidence: evidence }
          true
        else
          @held[candidate.discovered_url] = "Past-event status conflicts with future Dates" if past.present? && evidence.dates.any? { |value| Date.iso8601(value[0, 10]) >= Time.zone.today }
          @held[candidate.discovered_url] = "Dates missing; no confirmed past-event evidence" if evidence.status == "undated"
          false
        end
      end
    end

    def probe_budget_exhausted?
      @fresh_probe_count >= MAX_PROBES_PER_JOB || Time.current - @probe_started_at > PROBE_TIME_BUDGET
    end

    def validate_date_presence
      return unless @website.auto_pair_events?
      @snapshot.candidates.group_by { |candidate| identity(candidate.proposed_rdf_uri) }.each_value do |group|
        next unless group.size == 2 && group.map(&:language).sort == %w[en fr]
        excluded = group.count { |candidate| @excluded.key?(candidate.discovered_url) }
        if excluded == 1
          group.each do |candidate|
            @excluded.delete(candidate.discovered_url)
            @held[candidate.discovered_url] = "EN/FR lifecycle evidence disagrees; review Dates Sources"
          end
        end
      end
    end

    def import_groups(candidates)
      raise Invalid, "Unsupported Event language" unless candidates.all? { |candidate| %w[en fr].include?(candidate.language) }
      if !@website.auto_pair_events?
        raise Invalid, "Strict bilingual import requires automatic pairing" if @website.strict_pairing_verification? &&
          @plan.pages.map(&:language).uniq.size > 1
        return candidates.reject { |candidate| @held.key?(candidate.discovered_url) }.map { |candidate| [candidate] }
      end
      # Group by the explicit URI DSL key, independently of traversal order.
      candidates.group_by { |candidate| identity(candidate.proposed_rdf_uri) }.values.reject do |group|
        raise Invalid, "Ambiguous Event pairing key" unless group.map(&:language).uniq.size == group.size && group.size <= 2
        if group.any? { |candidate| @held.key?(candidate.discovered_url) }
          group.each { |candidate| @held[candidate.discovered_url] ||= "Counterpart needs Dates review" }
          next true
        end
        next false unless group.size == 2
        en = group.find { |candidate| candidate.language == "en" }
        fr = group.find { |candidate| candidate.language == "fr" }
        unless declared_pair_consistent?(en, fr)
          group.each { |candidate| @held[candidate.discovered_url] = "Declared language alternatives do not confirm this pair" }
          next true
        end
        decision = @decisions[en.discovered_url]
        if decision && (decision.action == "unpair" ||
            (decision.action == "pair" && decision.fr_url != fr.discovered_url))
          raise Invalid, "Automatic pairing conflicts with a saved review decision"
        end
        dates = group.map { |candidate| @probes.fetch(candidate.discovered_url).dates }
        if dates.first.blank? || dates.first != dates.last
          group.each { |candidate| @held[candidate.discovered_url] = "Independent EN/FR Dates disagree" }
          true
        else
          false
        end
      end
    end

    def review_state
      @website.pairing_review_decisions.order(:id).pluck(:id, :en_url, :fr_url, :action)
    end

    def publisher_links_required?
      @website.auto_pair_events? && (@website.seedurl == "placedesarts-com" || @website.test_copy_of_website&.seedurl == "placedesarts-com")
    end

    def declared_pair_consistent?(en, fr)
      entries = [en, fr].to_h do |candidate|
        [candidate.language, @probes.fetch(candidate.discovered_url).evidence.with_indifferent_access[:language_links]]
      end
      declared = entries.any? do |language, entry|
        entry && entry.with_indifferent_access.dig(:alternates, language == "en" ? "fr" : "en").present?
      end
      return true unless publisher_links_required? || declared
      [en, fr].all? do |candidate|
        other = candidate.language == "en" ? fr : en
        entry = entries[candidate.language]&.with_indifferent_access
        target = Addressable::URI.parse(other.discovered_url).normalize.to_s
        entry && entry[:valid] && Array(entry.dig(:alternates, other.language)) == [target]
      end
    rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
      false
    end

    def identity(value)
      value.sub(/\Afootlight:/, "http://kg.footlight.io/resource/")
    end

    def import_group(group)
      urls = group.map(&:discovered_url)
      keys = group.map { |candidate| identity(candidate.proposed_rdf_uri) }.uniq
      raise Invalid, "Incompatible pairing identities" unless keys.one?
      pages = @website.webpages.where(url: urls).lock.to_a
      pages.each do |page|
        candidate = group.find { |entry| entry.discovered_url == page.url }
        raise Invalid, "Existing URL class, language or identity conflicts with discovery" unless
          page.rdfs_class.name == "Event" && page.language == candidate.language
      end
      stored_keys = pages.map(&:rdf_uri).uniq
      raise Invalid, "Existing bilingual RDF identities conflict" if stored_keys.size > 1
      unless pages.size == 2 && group.size == 2
        raise Invalid, "Existing RDF identity disagrees with the proposed key" if pages.any? && identity(stored_keys.first) != keys.first
      end
      # Include CURIE owners and foreign websites. Never silently join a third
      # page, reassign an old identity, or merge two already distinct Events.
      aliases = (keys + stored_keys.map { |key| identity(key) }).uniq.flat_map do |key|
        [key, key.sub("http://kg.footlight.io/resource/", "footlight:")]
      end.uniq
      owners = Webpage.where(rdf_uri: aliases).lock.to_a
      # Switching back to one language preserves the previous counterpart.
      owners.each do |owner|
        next if owner.website_id == @website.id && urls.include?(owner.url)
        same_event = owner.website_id == @website.id && owner.rdfs_class.name == "Event" &&
          group.size == 1 && owner.language != group.first.language && pages.one?
        raise Invalid, "RDF identity already has an unrelated owner" unless same_event
      end
      raise Invalid, "RDF identity has duplicate language owners" if owners.group_by(&:language).values.any? { |entries| entries.size > 1 }
      key = stored_keys.first || owners.first&.rdf_uri || keys.first
      event_class = RdfsClass.find_by!(name: "Event")
      group.each do |candidate|
        next if pages.any? { |page| page.url == candidate.discovered_url }
        @created << @website.webpages.create!(url: candidate.discovered_url, language: candidate.language,
          rdf_uri: key, rdfs_class: event_class)
      end
      # Dated pages may return after their exclusion expires or is released.
      # A receipt identifies pages archived by this policy. Do not revive an
      # ordinarily archived historical Event merely because its XML URL remains.
      revived_urls = @website.resource_list_exclusions.where(url: urls).pluck(:url)
      @website.resource_list_exclusions.where(url: urls).delete_all
      pages.each do |page|
        page.update!(archive_date: Time.current.next_year) if revived_urls.include?(page.url) && page.archive_date && page.archive_date <= Time.current
      end
    end

    def apply_exclusions
      @website.resource_list_exclusions.where(url: @held.keys).delete_all
      @excluded.each do |url, entry|
        candidate = entry.fetch(:candidate)
        unless entry[:receipt]
          @website.resource_list_exclusions.find_or_initialize_by(url: url).update!(
            language: candidate.language, reason: "past_event", configuration_digest: @digest,
            checked_at: Time.current, retry_at: Time.current + EXCLUSION_RETRY,
            evidence: entry.fetch(:evidence).evidence)
        end
        # Historical Statements remain available; no absence-based deletion.
        @website.webpages.event_pages.where(url: url).active.each do |page|
          page.update!(archive_date: Time.current - 1.second)
        end
      end
    end

    def publish_lists
      @snapshot.to_h.fetch("pages").group_by { |page| page.fetch("webpage_id") }.each_value do |captures|
        GroupTest::REQUIRED_LABELS.each do |label|
          values = captures.flat_map { |page| page.fetch("results").fetch(label).fetch("values") }
          if label == "RDF Class"
            values = ["Event"]
          else
            # URL and URI order must stay aligned, including overlapping shards.
            pairs = captures.flat_map do |page|
              page.fetch("results").fetch("Webpage URL List").fetch("values")
                .zip(page.fetch("results").fetch("URI List").fetch("values"))
            end.uniq.reject { |url, _key| @excluded.key?(url) }
            values = pairs.map { |pair| pair[label == "URI List" ? 1 : 0] }
          end
          statement = Statement.lock.find(captures.first.fetch("results").fetch(label).fetch("statement_id"))
          next if label == "RDF Class" # fixed class configuration stays untouched
          raise Invalid, "Manual ResourceList override" if statement.manual?
          stamp = Time.current.floor(6)
          index = @snapshot.to_h.fetch("proofs").find { |proof| proof["webpage_id"] == captures.first.fetch("webpage_id") && proof["kind"] == "sitemap_index" }
          primary = index ? index.fetch("fetch") : captures.first.fetch("fetch")
          dependencies = captures.map { |capture| capture.fetch("fetch") }.uniq.reject { |fetch| fetch == primary }
          proof = { recorded_at: stamp.utc.iso8601(6), result: "saved", primary: primary,
            dependencies: dependencies.first(Statements::FetchProvenance::MAX_DEPENDENCIES),
            dependencies_incomplete: dependencies.size > Statements::FetchProvenance::MAX_DEPENDENCIES,
            resource_list_refresh_run_id: @run.id, discovery_snapshot_digest: @snapshot.digest }
          statement.update!(cache: JSON.generate(values), cache_refreshed: stamp, status: "ok",
            fetch_provenance: { saved: proof, attempt: proof })
        end
      end
    end
  end
end
