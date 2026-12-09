# frozen_string_literal: true

module ResourceLists
  # The ordinary, explicitly configured write path. Diagnostic run IDs are never
  # admission tokens. Collect and vet a fresh whole manifest, then recheck it and
  # publish URL/URI Statements, exclusions and missing Webpages in one transaction.
  class CoordinatedRefresh
    Invalid = Class.new(StandardError)
    MAX_PROBES_PER_JOB = 100
    PROBE_TIME_BUDGET = 3.minutes
    DatesPending = Class.new(StandardError)

    def self.call(website:, probe: nil, scheduled_at: nil, qa_pacer: nil, reconcile_run_id: nil)
      if qa_pacer && (!website.test_copy_of_website_id.present? || website.refresh_scheduled?)
        raise Invalid, "Paced QA refresh is restricted to an unscheduled website copy"
      end
      result = new(website: website, probe: probe, scheduled_at: scheduled_at, qa_pacer: qa_pacer, reconcile_run_id: reconcile_run_id).call
      if result && %w[imported imported_with_issues].include?(result.status) &&
          website.exclude_past_events? && HistoricalBacklogSweep.supported?(website) &&
          qa_pacer.nil? && probe.nil? && !result.details.key?("historical_backlog_queued_at")
        # Historical backlog processing is independent of pairing/import. It
        # must never roll back an already committed successful ResourceList run.
        begin
          # Record intent before enqueue: a synchronous queue adapter could
          # finish the sweep before this method returns. Never overwrite its
          # completed progress with a stale pre-sweep details hash.
          result.with_lock do
            result.update!(details: result.details.merge("historical_backlog_queued_at" => Time.current.iso8601(6)))
          end
          job = HistoricalBacklogSweepJob.perform_later(website.id, result.id)
          unless job
            result.with_lock { result.update!(details: result.details.except("historical_backlog_queued_at")) }
          end
        rescue StandardError => error
          Rails.logger.warn(event: "resource_lists.historical_backlog_enqueue_failed",
            website_id: website.id, run_id: result.id, error_class: error.class.name)
          begin
            result.with_lock { result.update!(details: result.details.except("historical_backlog_queued_at")) }
          rescue StandardError
            # The original import remains successful; a future refresh can retry.
          end
        end
      end
      # Continue the same immutable XML capture. Starting a new discovery on
      # every probe batch would repeatedly fetch XML and could change the
      # population midway through a historical decision.
      if result&.status == "awaiting_dates" && qa_pacer.nil?
        CoordinatedResourceListRefreshJob.set(wait: 5.seconds).perform_later(
          website.id, scheduled_at&.iso8601(6), result.id)
      end
      result
    end

    def initialize(website:, probe:, scheduled_at:, qa_pacer: nil, reconcile_run_id: nil)
      @website, @probe, @qa_pacer = website, probe, qa_pacer
      @scheduled_at, @reconcile_run_id = scheduled_at, reconcile_run_id
      @probes, @excluded, @created, @held, @pairing_warnings = {}, {}, [], {}, {}
      @fresh_probe_count = 0
      @reviewed_date_holds = []
      @identity_protection_holds = []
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
      raise Invalid, "Enable coordinated ResourceList discovery first" unless @website.coordinated_resource_list_refresh?
      @review_state = review_state
      @plan = DynamicDiscoveryPlan.parse(website: @website, raw: @website.resource_list_refresh_plan)
      if @reconcile_run_id
        @run = @website.resource_list_refresh_runs.find(@reconcile_run_id)
        return @run unless @website.resource_list_refresh_runs.order(id: :desc).pick(:id) == @run.id
        # The historical decision was already committed. Completion of ordinary
        # Event refreshes must not restart lifecycle classification.
        return @run if @run.details["historical_classification_complete"] &&
          @run.status.in?(%w[imported imported_with_issues])
        @snapshot = DiscoverySnapshot.from_h(@run.details.fetch("snapshot"))
      else
        @website.resource_list_refresh_runs.where(status: "running").update_all(status: "failed",
          completed_at: Time.current, error_message: "Worker interrupted; acquired Webpages retained")
        @run = @website.resource_list_refresh_runs.create!
        @snapshot = DynamicDiscovery.call(website: @website, plan: @plan, fetch_mode: nil, qa_pacer: @qa_pacer)
      end
      @probe_started_at = Time.current
      @digest = @snapshot.to_h.fetch("configuration_digest")
      raise Invalid, "ResourceList configuration changed" unless DiscoveryConfiguration.digest(@website) == @digest
      unless %w[complete_capture no_event_discovery].include?(@snapshot.status)
        # Keep the existing independent acquisition guarantee on partial XML
        # captures. Never use an incomplete inventory to authorize exclusion.
        acquire_webpages unless @reconcile_run_id
        @held.merge!(Array(@acquired_urls).index_with { "Incomplete inventory; webpage acquisition continues independently" })
        raise Invalid, "Incomplete ResourceList collection: #{@snapshot.errors.join(', ')}"
      end
      # Save the verified capture *before* the first bounded probe batch.
      # Historical classification is independent of Event Statement refresh,
      # KG reconciliation and bilingual identity association.
      @run.update!(details: @run.details.merge("snapshot" => @snapshot.to_h)) unless @reconcile_run_id
      candidates = vet_candidates
      protect_established_identities
      if @website.exclude_past_events?
        @run.update!(details: @run.details.merge("historical_classification_complete" => true))
      end
      # Only after classification is complete do ordinary Event refreshes enter
      # the queue. A resumed run must acquire its pages once, without XML reads.
      acquire_webpages unless @run.details.key?("acquired_webpage_ids")
      # Pairing audits must not veto an exclusion-only refresh. Both features
      # share discovery evidence, but are separately enabled concerns.
      if @website.auto_pair_events?
        @audit = StoredPairingAudit.from_snapshot(website: @website, snapshot: @snapshot.to_h, date_evidence: @probes)
        @comparison = PairingComparison.for_audit(website: @website, audit: @audit)
        raise Invalid, "Invalid reconciliation inputs: #{@comparison.errors.join(', ')}" if @comparison&.status == "invalid_records"
      end
      initially_excluded = @excluded.keys
      validate_date_presence
      # A bilingual conflict can revoke an earlier per-language historical
      # exclusion. The released URL must still enter normal extraction even
      # though its full refresh was intentionally skipped in the first pass.
      acquire_webpages if @website.exclude_past_events? && (initially_excluded - @excluded.keys).any?
      groups = import_groups(candidates)
      annotate_reconciliation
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
        raise Invalid, "ResourceList capture expired during vetting" if @run.created_at < Time.current - (@reconcile_run_id ? 48.hours : DynamicDiscovery::MAX_SKEW)
        validate_current_date_evidence!
        raise Invalid, "Reviewed Event Dates changed during reconciliation" unless reviewed_date_state(lock: true) == @reviewed_date_state
        apply_exclusions
        groups.each { |group| import_group(group) }
        publish_lists
        @run.update!(status: @held.empty? ? "imported" : "imported_with_issues", completed_at: Time.current,
          details: @run.details.merge({ reconciliation: (@comparison&.to_h), pairing_mode: (@comparison&.mode || @website.resource_list_pairing_mode), snapshot: @snapshot.to_h, created_webpage_ids: @created.map(&:id),
            excluded_urls: @excluded.keys, held_candidates: @held, pairing_warnings: @pairing_warnings, date_evidence: @probes.transform_values(&:to_h) }))
      end
      record_monitoring_success if @scheduled_at
      @run
    rescue DatesPending
      @run.update!(status: "awaiting_dates", completed_at: Time.current,
        details: @run.details.merge({ checked_count: (@probes.keys | @excluded.keys | @held.keys).size, total_count: @snapshot.candidates.size,
          configuration_digest: @digest, fresh_probe_count: @fresh_probe_count }))
      @run
    rescue StandardError => error
      annotate_reconciliation if @comparison
      @run&.update!(status: "failed", completed_at: Time.current,
        details: @run.details.merge("snapshot" => @snapshot&.to_h, "reconciliation" => @comparison&.to_h, "held_candidates" => @held),
        error_message: Distillator::PhantomjsRedaction.new(nil).call("#{error.class}: #{error.message}").first(1000)) unless @run&.reload&.status.in?(%w[imported imported_with_issues])
      if @scheduled_at && @plan
        @plan.pages.each do |page|
          Monitoring::ResourceListRefresh.failed(page, scheduled_at: @scheduled_at, phase: :refresh, error: error)
        end
      end
      raise
    end

    # Acquisition has its own commit boundary. A later reconciliation failure
    # cannot roll back pages or suppress their ordinary extraction jobs.
    def acquire_webpages
      @acquired_urls = []
      queued = []
      @website.with_lock do
        event_class = RdfsClass.find_by!(name: "Event")
        @snapshot.to_h.fetch("pages").each do |capture|
          result = capture.dig("results", "Webpage URL List")
          next unless result && result["status"] == "passed"
          Array(result["values"]).each do |url|
            receipt = @website.resource_list_exclusions.find_by(url: url)
            next if @website.exclude_past_events? && receipt&.current?(@digest) &&
              !reviewed_date_rows.joins(:webpage).where(webpages: { url: url }).exists? &&
              HistoricalExclusion.protection_reason(website: @website, url: url).nil?
            page = @website.webpages.find_by(url: url)
            if page && (page.rdfs_class.name != "Event" || page.language != capture["language"])
              @held[url] = "Existing URL class or language conflicts with discovery"
              next
            end
            unless page
              page = @website.webpages.create!(url: url, language: capture.fetch("language"), rdfs_class: event_class,
                rdf_uri: "urn:footlight:acquisition:#{@website.id}:#{Digest::SHA256.hexdigest(url)}", resource_list_identity_pending: true)
              @created << page
            end
            @acquired_urls << url
            extraction_digest = DiscoveryConfiguration.event_extraction_digest(page)
            fresh = page.resource_list_extraction_digest == extraction_digest && page.resource_list_refreshed_at && page.resource_list_refreshed_at >= 48.hours.ago
            inflight = page.resource_list_extraction_digest == extraction_digest && page.resource_list_refresh_requested_at && (!page.resource_list_refreshed_at || page.resource_list_refresh_requested_at > page.resource_list_refreshed_at) && page.resource_list_refresh_requested_at >= 30.minutes.ago
            # A confirmed-past page receives an archival receipt and never
            # needs a full Statement extraction just to decide its lifecycle.
            unless fresh || inflight || @qa_pacer || @excluded.key?(url)
              page.update!(resource_list_refresh_requested_at: Time.current, resource_list_extraction_digest: extraction_digest)
              queued << page.id
            end
          end
        end
        @run.update!(details: @run.details.merge("snapshot" => @snapshot.to_h,
          "acquired_webpage_ids" => @website.webpages.where(url: @acquired_urls).pluck(:id), "created_webpage_ids" => @created.map(&:id)))
      end
      queued.each_with_index do |id, index|
        begin
          RefreshWebpageJob.perform_later(id)
        rescue StandardError
          @website.webpages.where(id: queued.drop(index)).update_all(resource_list_refresh_requested_at: nil)
          raise
        end
      end
    end

    # Uses the independent Dates DSL and PdA publisher marker. This creates no
    # Event Statement, makes no KG request for unrelated properties, and never
    # assigns an RDF identity. Errors remain unverified instead of "undated".
    def probe_historical_dates(candidate)
      if @probe
        @probe.call(website: @website, candidate: candidate,
          **(@qa_pacer ? { qa_pacer: @qa_pacer } : {}))
      else
        CachedEventDatesProbe.call(website: @website, candidate: candidate,
          **(@qa_pacer ? { qa_pacer: @qa_pacer } : {}))
      end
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
        # Fail closed, but distinguish a stale row from a persisted probe
        # mismatch. URLs may contain private query parameters: log only a hash.
        persisted = JSON.parse(JSON.generate(row.result.to_h)) if row
        observed = JSON.parse(JSON.generate(result.to_h))
        checked_at = row&.checked_at
        now = Time.current
        reason = if row.nil?
          "missing"
        elsif row.configuration_digest != @digest
          "configuration_changed"
        elsif !row.current?(@digest, at: now)
          if checked_at.nil?
            "missing_timestamp"
          elsif checked_at > now + 1.second
            "future_timestamp"
          elsif checked_at < now - ResourceListDateEvidence::MAX_AGE
            "expired_timestamp"
          else
            "expired_or_invalid_timestamp"
          end
        elsif persisted["status"] != observed["status"]
          "status_changed"
        elsif persisted["dates"] != observed["dates"]
          "dates_changed"
        elsif persisted != observed
          "evidence_changed"
        end
        if reason
          skew = checked_at && (checked_at - now).round(3)
          raise Invalid, "Candidate Date evidence changed or expired (#{reason}; checked_at_minus_now_s=#{skew}; url_sha256=#{Digest::SHA256.hexdigest(url).first(12)})"
        end
      end
      @excluded.each do |_url, entry|
        next unless entry[:receipt]
        raise Invalid, "Past-event receipt changed during refresh" unless entry[:receipt].reload.current?(@digest)
      end
    end

    def vet_candidates
      @reviewed_date_rows = reviewed_date_rows.to_a
      @reviewed_date_state = reviewed_date_state
      @reviewed_dates_by_url = @reviewed_date_rows.group_by { |row| row.webpage.url }
      exclusions = @website.resource_list_exclusions.index_by(&:url)
      saved_dates = @website.resource_list_date_evidences.index_by { |row| [row.url, row.language] }
      # Historical exclusion needs Date/publisher evidence. Identity pairing does not:
      # URI correspondence and existing ownership are independent of Event Sources.
      require_dates = @website.exclude_past_events?
      @snapshot.candidates.reject do |candidate|
        receipt = exclusions[candidate.discovered_url]
        if @website.exclude_past_events? && receipt&.current?(@digest) && @reviewed_dates_by_url.fetch(candidate.discovered_url, []).empty?
          @excluded[candidate.discovered_url] = { candidate: candidate, receipt: receipt }
          next true
        end
        next false unless require_dates
        saved = saved_dates[[candidate.discovered_url, candidate.language]]
        # Reuse known positive evidence across captures while its configuration
        # is current. A failed probe only counts as checked in its own run:
        # an old "Event extraction pending" receipt must not block this new
        # independent classification for another 48 hours.
        usable_saved = saved&.current?(@digest) &&
          (saved.status != "unavailable" || saved.evidence.to_h["classification_run_id"] == @run.id) &&
          @reviewed_dates_by_url.fetch(candidate.discovered_url, []).none? { |row| row.updated_at > saved.checked_at } &&
          !(receipt && receipt.retry_at <= Time.current && saved.checked_at <= receipt.checked_at)
        if usable_saved
          evidence = saved.result
        else
          raise DatesPending if probe_budget_exhausted?
          begin
            evidence = probe_historical_dates(candidate)
          rescue QaFetchPacer::Stopped, EventDatesProbe::Blocked => error
            # A rate limit, publisher denial or QA request cap stops the
            # entire acceptance refresh before any ResourceList publication.
            raise Invalid, error.message
          rescue StandardError => error
            @held[candidate.discovered_url] = error.is_a?(Invalid) ? error.message : "Dates extraction unavailable (#{error.class.name})"
            @website.resource_list_date_evidences.find_or_initialize_by(url: candidate.discovered_url, language: candidate.language)
              .update!(configuration_digest: @digest, status: "unavailable", dates: [], checked_at: Time.current,
                evidence: { issue: @held.fetch(candidate.discovered_url), classification_run_id: @run.id })
            @fresh_probe_count += 1
            next false
          end
          @fresh_probe_count += 1
          raise Invalid, "Unconfirmed Event Dates" unless %w[dated undated].include?(evidence.status)
          row = @website.resource_list_date_evidences.find_or_initialize_by(
            url: candidate.discovered_url, language: candidate.language)
          row.update!(configuration_digest: @digest, status: evidence.status, dates: evidence.dates,
            evidence: evidence.evidence.to_h.merge(classification_run_id: @run.id), checked_at: Time.current)
          # Transactional validation compares exactly what was persisted.
          evidence = row.result
        end
        if evidence.status == "unavailable"
          @held[candidate.discovered_url] = evidence.evidence.with_indifferent_access[:issue] || "Dates extraction unavailable"
          next false
        end
        raise Invalid, "Unconfirmed Event Dates" unless %w[dated undated].include?(evidence.status)
        @probes[candidate.discovered_url] = evidence
        past = evidence.evidence.with_indifferent_access[:past_event]
        reviewed = @reviewed_dates_by_url.fetch(candidate.discovered_url, [])
        unless reviewed.empty?
          parsed = reviewed.map { |row| SavedEventDates.parse(row.cache) }
          values = parsed.all? ? parsed.flat_map { |value| value.fetch(:date_values) }.sort : nil
          if values.nil? || values != evidence.dates || (past.present? && values.any? { |value| Date.iso8601(value[0, 10]) >= Time.zone.today })
            @held[candidate.discovered_url] = "Reviewed Dates conflict with current extraction or past-event status"
            @reviewed_date_holds << candidate.discovered_url
            next false
          end
        end
        if @website.exclude_past_events? && HistoricalExclusion.confirmed_past?(evidence)
          @excluded[candidate.discovered_url] = { candidate: candidate, evidence: evidence }
          true
        else
          @held[candidate.discovered_url] = "Past-event status conflicts with future Dates" if past.present? && evidence.dates.any? { |value| Date.iso8601(value[0, 10]) >= Time.zone.today }
          @held[candidate.discovered_url] = "Dates missing; no confirmed past-event evidence" if evidence.status == "undated"
          false
        end
      end
    end

    def reviewed_date_rows
      Statement.joins(:webpage, source: :property).where(webpages: { website_id: @website.id },
        properties: { label: "Dates" }, manual: true, selected_individual: true).includes(:webpage).order(:id)
    end

    def reviewed_date_state(lock: false)
      rows = reviewed_date_rows
      rows = rows.lock if lock
      rows.map { |row| [row.id, row.webpage_id, row.source_id, row.cache, row.status, row.manual, row.selected_individual] }
    end

    def probe_budget_exhausted?
      @fresh_probe_count >= MAX_PROBES_PER_JOB || Time.current - @probe_started_at > PROBE_TIME_BUDGET
    end

    def validate_date_presence
      return unless @website.auto_pair_events?
      reconciliation_groups.each do |group|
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

    def protect_established_identities
      @excluded.keys.each do |url|
        reason = HistoricalExclusion.protection_reason(website: @website, url: url)
        next unless reason

        @excluded.delete(url)
        @held[url] = reason
        @identity_protection_holds << url
      end
    end

    def reconciliation_groups
      return @snapshot.candidates.map { |candidate| [candidate] } unless @comparison
      by_url = @snapshot.candidates.index_by(&:discovered_url)
      @comparison.rows.map { |row| (row[:en] + row[:fr]).filter_map { |entry| by_url[entry[:url]] } }
    end

    def import_groups(candidates)
      raise Invalid, "Unsupported Event language" unless candidates.all? { |candidate| %w[en fr].include?(candidate.language) }
      @resolved_identities = {}
      groups = if !@website.auto_pair_events? || @plan.pages.map(&:language).uniq.one?
        candidates.map { |candidate| [candidate] }
      else
        raise Invalid, "Bilingual reconciliation unavailable" unless @comparison
        table = PairingAuditTable.call(comparison: @comparison)
        table.filtered_rows.each do |row|
          # Dates are post-extraction diagnostics, never authority to assign an
          # RDF URI. Keep them visible in the audit table without blocking a
          # source-backed or reviewed correspondence.
          blockers = row[:review_flags] - %w[one_existing_identity divergent_dates independent_dates_missing ambiguous_dates]
          next if blockers.empty? || (row[:en] + row[:fr]).all? { |entry| @excluded.key?(entry[:url]) }
          (row[:en] + row[:fr]).each { |entry| @held[entry[:url]] ||= blockers.join(", ") }
        end
        reconciliation_groups
      end
      groups.filter_map do |group|
        next if group.all? { |candidate| @excluded.key?(candidate.discovered_url) }
        if group.any? { |candidate| @held.key?(candidate.discovered_url) || @excluded.key?(candidate.discovered_url) }
          group.each { |candidate| @held[candidate.discovered_url] ||= "Counterpart needs review" }
          next
        end
        if @website.auto_pair_events? && @plan.pages.map(&:language).uniq.size > 1
          unless group.size == 2 && group.map(&:language).sort == %w[en fr]
            group.each { |candidate| @held[candidate.discovered_url] = "Missing or ambiguous counterpart" }
            next
          end
          en, fr = %w[en fr].map { |language| group.find { |candidate| candidate.language == language } }
          reviewed = @comparison.rows.any? { |row| row[:review_action] == "pair" && Array(row[:review_issues]).empty? &&
            row[:en].one? && row[:fr].one? && row[:en].first[:url] == en.discovered_url && row[:fr].first[:url] == fr.discovered_url }
          unless reviewed || declared_pair_consistent?(en, fr)
            group.each { |candidate| @held[candidate.discovered_url] = "Declared language alternatives conflict with this pair" }
            next
          end
          if @comparison.mode == "natural" && !reviewed && !natural_pair_supported?(en, fr)
            group.each { |candidate| @held[candidate.discovered_url] = "Natural list position alone does not establish bilingual correspondence" }
            next
          end
          dates = group.map { |candidate| @probes[candidate.discovered_url]&.dates }
          if dates.all?(&:present?) && dates.uniq.size > 1
            group.each { |candidate| @pairing_warnings[candidate.discovered_url] = "Independent EN/FR Dates differ; review Statements" }
          end
        end
        resolved = resolve_group(group)
        if resolved[:blockers].any? { |issue| issue.include?("cross-website") }
          group.each { |candidate| @held[candidate.discovered_url] = resolved[:blockers].join(", ") }
          next
        end
        if resolved[:blockers].any?
          group.each { |candidate| @held[candidate.discovered_url] = resolved[:blockers].join(", ") }
          next
        end
        group.each { |candidate| @resolved_identities[candidate.discovered_url] = resolved[:rdf_uri] }
        group
      end
    end

    def resolve_group(group, lock: false)
      ReviewedImportManifest.resolve_identity(website: @website, lock: lock,
        candidates: group.map { |candidate| { url: candidate.discovered_url, language: candidate.language, key: candidate.proposed_rdf_uri } })
    end

    def annotate_reconciliation
      @comparison&.rows&.each do |row|
        urls = (row[:en] + row[:fr]).map { |item| item[:url] }
        row[:import_issues] = urls.filter_map { |url| @held[url] }.uniq
        row[:excluded_from_import] = urls.any? && urls.all? { |url| @excluded.key?(url) }
      end
    end

    def review_state
      @website.pairing_review_decisions.order(:id).pluck(:id, :en_url, :fr_url, :action)
    end

    def pairing_link_evidence(candidate)
      saved = @probes[candidate.discovered_url]&.evidence ||
        @website.webpages.find_by(url: candidate.discovered_url)&.resource_list_fetch_evidence
      saved&.with_indifferent_access&.[](:language_links)&.with_indifferent_access
    end

    def declared_pair_consistent?(en, fr)
      [en, fr].all? do |candidate|
        other = candidate.language == "en" ? fr : en
        entry = pairing_link_evidence(candidate)
        next true unless entry
        links = Array(entry.dig(:alternates, other.language))
        strong_conflict = Array(entry[:reasons]).any? { |reason| %w[untrusted_page_content wrong_html_language canonical_identity_mismatch].include?(reason) }
        !strong_conflict && (links.empty? || links == [Addressable::URI.parse(other.discovered_url).normalize.to_s])
      end
    rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
      false
    end

    # Natural list position has no identity authority. Require previously
    # shared RDF ownership, reciprocal publisher links or operator review.
    # Dates/Price/Location are QA signals, never correspondence keys.
    def natural_pair_supported?(en, fr)
      pages = @website.webpages.event_pages.resolved_identity.where(url: [en.discovered_url, fr.discovered_url]).to_a
      return true if pages.size == 2 && pages.map(&:rdf_uri).uniq.one?
      reciprocal = [en, fr].all? do |candidate|
        other = candidate.language == "en" ? fr : en
        links = pairing_link_evidence(candidate)
        links && links[:valid] && Array(links.dig(:alternates, other.language)) == [Addressable::URI.parse(other.discovered_url).normalize.to_s]
      end
      reciprocal == true
    rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
      false
    end

    def import_group(group)
      urls = group.map(&:discovered_url)
      resolved = resolve_group(group, lock: true)
      raise Invalid, resolved[:blockers].join(", ") if resolved[:blockers].any?
      pages, key = resolved.values_at(:pages, :rdf_uri)
      raise Invalid, "RDF ownership changed during reconciliation" unless group.all? { |candidate| @resolved_identities[candidate.discovered_url] == key }
      pages.select(&:resource_list_identity_pending?).each do |page|
        page.update!(rdf_uri: key, resource_list_identity_pending: false)
      end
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
      protected_holds = @reviewed_date_holds | @identity_protection_holds
      @website.resource_list_exclusions.where(url: @held.keys - protected_holds).delete_all
      # Keep an expired provenance receipt so a later verified recovery can
      # reverse policy archival without treating a review hold as suppression.
      @website.resource_list_exclusions.where(url: protected_holds).update_all(retry_at: Time.current)
      @excluded.each do |url, entry|
        candidate = entry.fetch(:candidate)
        # The lifecycle decision is independent of pairing. Keep receipts,
        # archive dates and statements intact under the existing transaction.
        HistoricalExclusion.archive!(website: @website, url: url, language: candidate.language,
          digest: @digest, probe: entry[:evidence], receipt: entry[:receipt])
      end
    end

    def publish_lists
      @snapshot.to_h.fetch("pages").group_by { |page| page.fetch("webpage_id") }.each_value do |captures|
        labels = GroupTest::REQUIRED_LABELS + (captures.first.fetch("results").key?("Pairing Key List") ? GroupTest::OPTIONAL_LABELS : [])
        labels.each do |label|
          values = captures.flat_map { |page| page.fetch("results").fetch(label).fetch("values") }
          if label == "RDF Class"
            values = ["Event"]
          else
            # URL and URI order must stay aligned, including overlapping shards.
            pairs = captures.flat_map do |page|
              urls = page.fetch("results").fetch("Webpage URL List").fetch("values")
              keys = page.fetch("results").fetch(label == "Pairing Key List" ? label : "URI List").fetch("values")
              urls.zip(keys)
            end.uniq.reject { |url, _key| @excluded.key?(url) }
            values = pairs.map { |url, key| label == "URI List" ? (@resolved_identities[url] || key) : (label == "Pairing Key List" ? key : url) }
          end
          statement = Statement.lock.find(captures.first.fetch("results").fetch(label).fetch("statement_id"))
          next if label == "RDF Class" # fixed class configuration stays untouched
          raise Invalid, "Manual ResourceList override" if statement.manual?
          stamp = Time.current.floor(6)
          index = @snapshot.to_h.fetch("proofs").find { |proof| proof["webpage_id"] == captures.first.fetch("webpage_id") && proof["kind"] == "sitemap_index" }
          primary = index ? index.fetch("fetch") : captures.first.fetch("fetch")
          documents = captures.flat_map do |capture|
            evidence = capture.fetch("fetch_provenance", {})
            [capture.fetch("fetch"), evidence["primary"], *Array(evidence["dependencies"])].compact
          end
          dependencies = documents.uniq.reject { |fetch| fetch == primary }
          proof = { recorded_at: stamp.utc.iso8601(6), result: "saved", primary: primary,
            dependencies: dependencies.first(Statements::FetchProvenance::MAX_DEPENDENCIES),
            dependencies_incomplete: dependencies.size > Statements::FetchProvenance::MAX_DEPENDENCIES || captures.any? { |capture| capture.dig("fetch_provenance", "dependencies_incomplete") },
            resource_list_refresh_run_id: @run.id, discovery_snapshot_digest: @snapshot.digest }
          statement.update!(cache: JSON.generate(values), cache_refreshed: stamp, status: "ok",
            fetch_provenance: { saved: proof, attempt: proof })
        end
      end
    end
  end
end
