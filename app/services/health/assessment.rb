require "set"

module Health
  class Assessment
    VERSION = 1
    DIMENSIONS = %w[coverage correctness consistency freshness reliability].freeze

    def self.call(**options) = new(**options).call

    # Routine page rendering must survive unavailable evidence. Strict diagnostic
    # execution still fails its own receipt, rather than recording a fake pass.
    def self.routine(website:, webpage: nil)
      call(website: website, webpage: webpage)
    rescue StandardError => error
      Rails.logger.warn(event: "health.routine_unavailable", website_id: website.id, error_class: error.class.name)
      { schema_version: VERSION, scope: webpage ? "event" : "website", website_id: website.id, webpage_id: webpage&.id,
        as_of: Time.current.iso8601(6), basis: "saved_evidence", configuration_digest: nil,
        dimensions: DIMENSIONS.index_with { { state: "unverified", finding: "Saved evidence could not be assessed. Inspect the diagnostic status; operational data is unchanged.", metrics: {} } },
        cohorts: {}, confidence: { complete_sample: false }, findings: [], highest_hazard: nil,
        measurements: {}, summary: { state: "neutral", basis: "saved_evidence", overall_health_verified: false },
        next_diagnostic: { label: "Inspect health diagnostic evidence", path: Rails.application.routes.url_helpers.website_health_path(website), reason: "Assessment evidence is unavailable." } }
    end

    def initialize(**options)
      @evidence = Evidence.new(**options)
      @findings = []
      @dimensions = {}
    end

    def call
      coverage
      correctness
      consistency
      freshness
      reliability
      ranked = @findings.sort_by { |finding| [-Risk::ORDER.fetch(finding[:sign]), -(finding[:priority] || 0), finding[:code]] }
      report = { schema_version: VERSION, scope: @evidence.webpage ? "event" : "website", website_id: site.id,
        webpage_id: @evidence.webpage&.id, as_of: @evidence.as_of.iso8601(6), basis: "saved_evidence",
        configuration_digest: @evidence.configuration_digest, dimensions: @dimensions,
        schedule_observation: @evidence.schedule_observation,
        operational_activity: site.operational_status,
        refresh_observation: @evidence.webpage ? nil : refresh_observation,
        resource_list_observation: @evidence.webpage ? nil : resource_list_observation,
        delivery_expectation: @evidence.webpage ? nil : delivery_expectation,
        pipeline: source_to_event_pipeline,
        measurements: measurements,
        transition_observation: transition_observation,
        transition_findings: transition_findings,
        acquisition_observation: acquisition_observation,
        statement_findings: statement_findings,
        date_evidence_findings: date_evidence_findings,
        cohorts: { assessed_event_resources: @evidence.groups.size - @evidence.pending.size,
          current_resolved_events: current_resolved.size, confirmed_historical_resources: (@evidence.historical.keys - @evidence.pending.keys).size,
          confirmed_historical_candidate_pages: (@evidence.historical.keys & @evidence.pending.keys).size,
          temporally_unresolved_resources: @evidence.unresolved.size,
          current_with_unresolved_time: (@evidence.current.keys & @evidence.unresolved.keys).size,
          pending_identity_pages: @evidence.pending.values.flatten.size },
        confidence: { inspected_webpages: @evidence.pages.size, scope_webpages: @evidence.total_pages,
          complete_sample: @evidence.complete_sample?, independent_inventory: !!(@evidence.inventory && @evidence.inventory[:source_verified] && @evidence.inventory[:comparable]),
          inventory_current: !!@evidence.fresh_inventory?, semantic_accuracy: "not_independently_checked",
          artsdata_delivery: @evidence.qa? ? "not_applicable" : "unverified",
          publisher_catalogue_completeness: "unverified", reviewed_statement_history: "unverified",
          inventory_scope: "configured_resource_list_capture",
          inventory_evidence: @evidence.inventory&.slice(:run_id, :kind, :observed_at, :completed_at, :comparable) },
        operational_issues: operational_issues,
        findings: ranked, highest_hazard: ranked.first&.fetch(:sign),
        next_diagnostic: next_diagnostic,
        limitations: ["Saved values do not prove agreement with the live publisher.",
          "Past-only Dates without independent past-event evidence remain temporally unresolved.",
          "Artifact-level Artsdata callbacks do not establish dataset lineage or current graph contents."] }
      report[:summary] = AssessmentSummary.call(report)
      report[:traffic_signals] = TrafficSignals.call(report)
      report
    end

    private

    def transition_observation
      return if @evidence.webpage

      @transition_observation ||= TransitionObservation.call(website: site, as_of: @evidence.as_of)
    end

    # Supplemental diagnostics must not invalidate independently assessed Health.
    # An unavailable projection is not evidence that no findings exist.
    def transition_findings
      return if @evidence.webpage

      TransitionFindings.call(website: site, evidence: @evidence, observation: transition_observation)
    rescue StandardError => error
      Rails.logger.warn(event: "health.transition_findings_unavailable", website_id: site.id, error_class: error.class.name)
      { schema_version: TransitionFindings::VERSION, website_id: site.id, basis: "qualified_transition_diagnostics",
        state: "unavailable", current_serving_health: "unverified", total_findings: nil, findings_truncated: nil, findings: [] }
    end

    def acquisition_observation
      @acquisition_observation ||= AcquisitionObservation.call(evidence: @evidence)
    end

    def site = @evidence.website
    def routes = Rails.application.routes.url_helpers

    # A separate site-impact triage queue. Keep five-dimensional evidence and
    # Risk findings unchanged: a missing receipt is not a confirmed failure.
    def delivery_expectation
      @delivery_expectation ||= DeliveryExpectation.call(website: site, as_of: @evidence.as_of)
    end

    def refresh_observation
      @refresh_observation ||= RefreshObservation.call(website: site, as_of: @evidence.as_of)
    end

    def resource_list_observation
      @resource_list_observation ||= ResourceListObservation.call(website: site, as_of: @evidence.as_of, refresh: refresh_observation)
    end

    def operational_issues
      return [] if @evidence.webpage
      @operational_issues ||= build_operational_issues
    end

    def build_operational_issues
      issues = []
      if (issue = refresh_observation[:issue])
        issues << issue.merge(path: routes.website_refresh_diagnostics_path(site, cycle_id: refresh_observation[:cycle_id]),
          cycle_id: refresh_observation[:cycle_id])
      end
      if (issue = resource_list_observation[:issue])
        issues << issue.merge(path: routes.website_refresh_diagnostics_path(site, cycle_id: refresh_observation[:cycle_id]),
          cycle_id: refresh_observation[:cycle_id])
      end
      # Surface already-assessed collection failures in the primary queue.
      # Reuse the reliability evidence and its scoped investigation link.
      @findings.each do |finding|
        next unless finding[:sign] == "danger" && finding[:code].in?(%w[latest_collection_failed latest_source_diagnostic_failed])
        link = finding[:links]&.first
        next unless link

        issues << operational_issue(finding[:code], 2, "danger", finding[:reason], link[:path])
      end
      blocked = acquisition_observation.fetch(:blocked_fetches)
      if blocked[:open_incidents].positive?
        issues << operational_issue("recorded_blocked_fetches", 6, "caution",
          "#{blocked[:open_incidents]} unresolved monitored fetch-block incidents; inspect recorded attempts and backend context. Current serving availability is not established.",
          routes.monitoring_path(seedurl: site.seedurl))
      end
      if site.exclude_past_events?
        readiness = EventLifecycle::Readiness.call(site)
        unless readiness[:ready]
          issues << operational_issue("historical_policy_not_ready", 3, "caution",
            "Confirmed-past handling is enabled but its policy, Dates DSL or saved-document isolation needs attention.",
            routes.website_path(site, anchor: "saved-event-lifecycle"))
        end
        operation = site.event_lifecycle_runs.order(id: :desc).first
        if operation && (operation.status.in?(%w[failed stale enqueue_failed batch_limit no_progress]) ||
            operation.counts.values_at("held", "unavailable").sum(&:to_i).positive?)
          issues << operational_issue("historical_operation_needs_review", 3, "caution",
            "The latest saved-page operation has unresolved evidence or requires recovery; inspect its recorded decisions.",
            routes.website_path(site, anchor: "saved-event-lifecycle"))
        end
      end
      if @evidence.schedule_observation[:state] == "configuration_incomplete"
        issues << operational_issue("refresh_schedule_incomplete", 6, "caution",
          "A refresh interval is configured but scheduling prerequisites are incomplete or invalid.",
          routes.website_path(site))
      end
      delivery = delivery_expectation
      if delivery[:state] == "overdue"
        issues << operational_issue(DeliveryExpectation::CODE, 1, "danger", delivery[:summary],
          routes.messages_path(seedurl: site.seedurl), observed_at: delivery[:deadline], deadline: delivery[:deadline], scheduled_at: delivery[:scheduled_at],
          last_successful_import_at: delivery[:last_successful_import_at])
      end
      publication_cycle = site.refresh_cycles.where(operation_kind: "publish").order(id: :desc).first
      if (count = refresh_observation[:task_counts].fetch("completed_with_issues", 0)).positive?
        issues << operational_issue("event_extraction_completed_with_issues", 4, "caution",
          "#{count} Webpage refresh tasks completed with extraction issues; unrelated processing and eligible publication may proceed. Review the affected pages; failed discovery is not verified inventory.",
          routes.website_refresh_diagnostics_path(site, cycle_id: refresh_observation[:cycle_id]), affected_count: count, affected_unit: "webpage refresh tasks")
      end
      if publication_cycle&.status == "failed" && publication_cycle.error_message.to_s.start_with?("Export requires review")
        issues << operational_issue("artsdata_export_failed", 1, "danger",
          "The latest scheduled Artsdata export failed; delivery needs investigation.",
          routes.website_refresh_diagnostics_path(site, cycle_id: publication_cycle.id))
      end

      # A ResourceList may be owned by another Website and target this one.
      # Absence is an orange configuration risk, never proof of a failed fetch.
      lists = Distillator::TransitionEventInventory.list_pages(site.id)
      languages = lists.distinct.pluck(:language).compact.map(&:downcase).uniq
      expected_languages = case site.resource_list_language_mode
      when "bilingual" then %w[en fr]
      when "single" then [site.default_language.to_s.downcase]
      else
        observed_languages = site.webpages.event_pages.distinct.pluck(:language).compact.map(&:downcase)
        (observed_languages + [site.default_language.to_s.downcase]).uniq
      end
      missing_languages = expected_languages.reject(&:blank?) - languages
      if missing_languages.any?
        issues << operational_issue("missing_resource_list_language", 2, "caution",
          "No ResourceList is configured for #{missing_languages.map(&:upcase).join(', ')}; check discovery settings before new Events are missed.",
          routes.webpages_path(seedurl: site.seedurl))
      elsif languages.empty?
        issues << operational_issue("no_resource_list", 2, "caution",
          "No ResourceList is configured; confirm whether this Website intentionally uses another discovery method.",
          routes.webpages_path(seedurl: site.seedurl))
      end

      # A website-wide required-property failure can prevent any current Event
      # from being publishable. Location OR VirtualLocation satisfies location.
      if current_resolved.any?
        requirements = @evidence.current_requirements
        %w[Title Dates Location].each do |label|
          next unless requirements.values.all? { |missing| missing.any? { |item| item[:field] == label } }
          issues << operational_issue("all_current_events_missing_#{label.downcase}", 3, "danger",
            "All #{requirements.size} current Events lack usable #{label == 'Location' ? 'Location or VirtualLocation' : label} data; this blocks the publication requirement.",
            population_path("current_requirements"), affected_count: requirements.size, affected_unit: "Event identities",
            affected_webpages: current_resolved.values.sum(&:size))
        end
      end

      if current_resolved.any?
        affected_groups = current_resolved.select { |_key, members| @evidence.issues_for(members).any? }
        affected = affected_groups.size
        if affected.positive? && affected < current_resolved.size
          issues << operational_issue("individual_event_requirements", 4, "caution",
            "#{affected}/#{current_resolved.size} current Events lack usable publication requirements.",
            population_path("current_requirements"), affected_count: affected, affected_unit: "Event identities",
            affected_webpages: affected_groups.values.sum(&:size))
        end
      end

      # Date gaps outside the current population are invisible to the
      # current-required-field denominator. Keep them a review observation,
      # not an assertion that these identities are live or must be refreshed.
      date_gaps = date_evidence_findings.fetch(:unresolved_only_date_gaps)
      if date_gaps.positive?
        issues << operational_issue("unresolved_date_evidence", 6, "caution",
          "#{date_gaps} unresolved-only Event identities lack usable or unambiguous Date evidence; current status is not established.",
          population_path("unresolved_date_gaps"), affected_count: date_gaps, affected_unit: "Event identities",
          affected_webpages: date_evidence_findings.fetch(:unresolved_only_date_gap_webpages))
      end

      # Status is independent of extraction attempt provenance. A saved
      # missing/problem status outranks an OK/Updated status with a failed
      # latest attempt, which in turn outranks timestamp-only currency risk.
      [
        [:critical_problem_status, "critical_extraction_problems", 4, 0, "have saved problem status on required fields of current Events"],
        [:other_problem_status, "selected_extraction_problems", 5, 0, "have saved problem status outside the current required-field population"],
        [:critical_missing_status, "critical_missing_statements", 4, 0, "have saved missing status on required fields of current Events"],
        [:other_missing_status, "other_missing_statements", 5, 0, "have saved missing status outside the current required-field population"],
        [:critical_failed_with_reviewable_status, "critical_failed_attempts", 4, 1, "have OK/Updated status but a recorded failed latest extraction on required fields of current Events"],
        [:other_failed_with_reviewable_status, "other_failed_attempts", 5, 1, "have OK/Updated status but a recorded failed latest extraction outside the current required-field population"],
        [:critical_source_update, "critical_source_currency", 4, 2, "predate Source updates on required fields of current Events"],
        [:other_source_update, "other_source_currency", 5, 2, "predate Source updates outside the current required-field population"]
      ].each do |kind, code, priority, attention_rank, description|
        group = statement_findings.fetch(kind)
        next if group[:statements].zero?

        detail = "#{group[:statements]} selected non-manual Statements #{description} across #{group[:sources]} Sources; #{group[:current_event_identities]} current Event identities affected."
        if priority == 4
          detail += " #{group[:current_identities_missing_same_requirement]} also lack the corresponding saved publication requirement; causality is not established."
        end
        detail += " Source timestamps do not prove DSL changes." if attention_rank == 2
        issues << operational_issue(code, priority, "caution", detail, population_path(kind.to_s),
          affected_count: group[:statements], affected_unit: "Statements", affected_webpages: group[:webpages],
          current_event_identities: group[:current_event_identities], attention_rank: attention_rank,
          current_identities_missing_same_requirement: group[:current_identities_missing_same_requirement])
      end

      if site.operational_status == "inactive"
        issues = issues.map do |issue|
          issue.merge(observed_state: issue[:state], state: "caution", operational_obligation: "suspended")
        end
      end
      adjustments = PriorityAdjustments.for_websites([site], as_of: @evidence.as_of)
      PriorityAdjustments.apply(site, "health", issues, adjustments).sort_by { |issue| OperationalOrder.key(issue) }
    end

    def operational_issue(code, priority, state, summary, path, **exposure)
      { code: code, priority: priority, state: state, summary: summary, path: path }.merge(exposure)
    end

    # Event-type funnel: archive_date controls an operating horizon, not the
    # semantic current/historical classification. Group ALL saved public Event
    # webpages before classifying identities. Otherwise a future-dated Event
    # with an expired archive_date vanishes from the funnel despite appearing
    # in the Website Health correctness assessment.
    def source_to_event_pipeline
      return { verified: false, reason: "Event Health is identity scoped; use Website Health for the Event inventory." } if @evidence.webpage
      pages = @evidence.pages
      unless @evidence.complete_sample?
        return { verified: false,
          reason: "Only #{pages.size}/#{@evidence.total_pages} saved public Event webpages were inspected.",
          total_saved_event_pages: @evidence.total_pages, inspected_pages: pages.size }
      end

      active_pages, archived_pages = pages.partition do |page|
        page.archive_date.nil? || page.archive_date > @evidence.as_of
      end
      groups = @evidence.groups
      pending_keys = groups.keys & @evidence.pending.keys
      current_keys = (groups.keys & @evidence.current.keys) - pending_keys
      historical_keys = (groups.keys & @evidence.historical.keys) - pending_keys - current_keys
      unresolved_only_keys = groups.keys - pending_keys - current_keys - historical_keys
      current_ready = current_keys.count { |key| @evidence.issues_for(groups.fetch(key)).empty? }
      archived_ids = archived_pages.map(&:id).to_set
      current_with_archived_pages = current_keys.count do |key|
        groups.fetch(key).any? { |page| archived_ids.include?(page.id) }
      end
      current_only_archived_pages = current_keys.count do |key|
        groups.fetch(key).all? { |page| archived_ids.include?(page.id) }
      end

      pages_with_selected_extraction = Statement.joins(:source)
        .where(webpage_id: pages.map(&:id), selected_individual: true, sources: { selected: true })
        .where.not(cache_refreshed: nil).distinct.pluck(:webpage_id).to_set
      active_ids = active_pages.map(&:id)
      active_ids_set = active_ids.to_set
      active_currency = StatementCurrency.summarize(currency_rows.select { |row| active_ids_set.include?(row[0]) },
        website_id: site.id, as_of: @evidence.as_of, target: @evidence.target_seconds)
      expected = @dimensions.dig("coverage", :metrics, :expected_source_urls)
      acquired = @dimensions.dig("coverage", :metrics, :acquired_source_urls)

      { verified: true, total_saved_event_pages: pages.size,
        active_event_pages: active_pages.size, archived_event_pages: archived_pages.size,
        with_selected_extraction: pages_with_selected_extraction.size,
        without_selected_extraction: pages.size - pages_with_selected_extraction.size,
        active_with_selected_extraction: active_pages.count { |page| pages_with_selected_extraction.include?(page.id) },
        page_level_publishable: Webpage.where(id: active_ids).publishable.count,
        identity_groups: groups.size, pending_identity_groups: pending_keys.size,
        pending_identity_pages: pending_keys.sum { |key| groups.fetch(key).size },
        resolved_identity_groups: groups.size - pending_keys.size,
        current_resolved_events: current_keys.size,
        historical_identity_groups: historical_keys.size,
        unresolved_only_identity_groups: unresolved_only_keys.size,
        current_requirements_met: current_ready, current_requirements_missing: current_keys.size - current_ready,
        current_with_archived_pages: current_with_archived_pages,
        current_only_archived_pages: current_only_archived_pages,
        current_time_uncertain: (current_keys & @evidence.unresolved.keys).size,
        total_time_uncertain: @evidence.unresolved.size,
        bilingual_paired: @dimensions.dig("consistency", :metrics, :bilingual_current_identities_paired),
        statement_population_version: StatementCurrency::VERSION,
        active_selected_statements: active_currency[:selected_statements],
        active_stale_statements: active_currency[:extraction_age_exceeded_or_missing],
        active_source_changes_since_extraction: active_currency[:source_changed_since_extraction],
        active_all_selected_statements: active_currency[:all_selected_statements],
        active_manual_selected_statements: active_currency[:manual_selected_statements],
        active_manual_predates_source_update: active_currency[:manual_predates_source_update],
        source_verified: !!@evidence.inventory&.values_at(:source_verified, :comparable)&.all?,
        source_expected_urls: expected, source_acquired_urls: acquired,
        source_snapshot_at: @evidence.inventory&.fetch(:observed_at) }
    end

    def measurements
      temporal = @evidence.temporal_resolution
      correctness = @dimensions.fetch("correctness").fetch(:metrics)
      freshness = @dimensions.fetch("freshness").fetch(:metrics)
      coverage = @dimensions.fetch("coverage").fetch(:metrics)
      inventory = @evidence.inventory
      refs = inventory ? [{ kind: inventory[:kind], id: inventory[:run_id] }] : []
      verified_capture = inventory && inventory[:source_verified] && inventory[:comparable]
      capture_currency = if verified_capture && @evidence.target_seconds
        @evidence.fresh_inventory? ? "current" : "stale"
      else
        "unverified"
      end
      data = {}
      add_measure = ->(key, **options) { data[key] = Measurement.count(key: key, evidence: @evidence, **options) }
      add_measure.call("events.temporal_resolution", numerator: temporal.fetch(:resolved), denominator: temporal.fetch(:total),
        details: temporal, evidence_refs: refs)
      add_measure.call("events.saved_requirements", numerator: correctness.fetch(:publishable_requirements_met),
        denominator: correctness.fetch(:assessed_current_resolved_events), evidence_refs: refs)
      unless @evidence.webpage
        # Historical/incompatible captures remain inspectable through existing
        # receipts; only verified comparable captures establish this denominator.
        add_measure.call("discovery.configured_urls_acquired",
          numerator: verified_capture ? coverage[:acquired_source_urls] : nil,
          denominator: verified_capture ? coverage[:expected_source_urls] : nil,
          observed_at: inventory&.fetch(:observed_at), evidence_refs: refs, currency: capture_currency,
          configuration_comparable: inventory&.fetch(:comparable), complete_scope: @evidence.acquisition_scope_complete?,
          details: { capture_verified: inventory ? inventory[:source_verified] : nil,
            completeness_basis: @evidence.complete_sample? ? "complete_event_sample" :
              (@evidence.acquisition_scope_complete? ? "full_url_query_no_applicable_past_receipts" : "capture_or_past_exclusion_scope_unverified"),
            publisher_catalogue_completeness: "unverified",
            latest_collection_status: @evidence.latest_attempt&.status,
            latest_collection_id: @evidence.latest_attempt&.id })
      end
      add_measure.call("extraction.outside_age_target",
        numerator: freshness[:extraction_age_exceeded_or_missing], denominator: freshness[:selected_statements],
        applicable: !freshness[:freshness_target_seconds].nil?,
        details: { target_seconds: freshness[:freshness_target_seconds], target_basis: freshness[:target_basis],
          oldest_selected_extraction_at: freshness[:oldest_selected_extraction_at],
          all_selected_statements: freshness[:all_selected_statements],
          manual_selected_statements: freshness[:manual_selected_statements],
          other_excluded_selected_statements: freshness[:other_excluded_selected_statements] })
      add_measure.call("extraction.predates_source_update", numerator: freshness[:source_changed_since_extraction],
        denominator: freshness[:source_update_comparable_statements],
        details: { selected_statements: freshness[:selected_statements],
          missing_comparison_timestamps: freshness[:selected_statements] - freshness[:source_update_comparable_statements],
          manual_predates_source_update: freshness[:manual_predates_source_update],
          manual_source_update_comparable_statements: freshness[:manual_source_update_comparable_statements],
          limitation: "Source.updated_at is a proxy for configuration change, not an executed revision identifier." })
      data
    end

    def current_pending = @evidence.pending.slice(*@evidence.current.keys)
    def current_resolved = @evidence.current_resolved

    def population_path(population, **options)
      options = options.merge(population: population)
      @evidence.webpage ? routes.webpage_health_path(@evidence.webpage, **options) : routes.website_health_path(site, **options)
    end
    def page_links(members)
      members.first(10).map { |page| { label: "Webpage ##{page.id}", path: routes.webpage_path(page) } }
    end

    def add(code, dimension, reason, impact:, affected:, denominator: nil, integrity: false, links: [], observed_at: nil, unit: "events", exposure_kind: "observed_prevalence")
      @findings << Risk.finding(code: code, dimension: dimension, reason: reason, impact: impact,
        affected: affected, denominator: denominator, integrity: integrity, links: links, observed_at: observed_at, unit: unit, exposure_kind: exposure_kind)
    end

    def dimension(name, finding, metrics = {}, known: true, applicable: true, complete_scope: @evidence.complete_sample?)
      signs = @findings.select { |item| item[:dimension] == name }.map { |item| item[:sign] }
      state = signs.max_by { |sign| Risk::ORDER.fetch(sign) }
      state ||= applicable ? (known ? "observed" : "unverified") : "not_applicable"
      state = "unverified" if state == "observed" && !complete_scope
      @dimensions[name] = { state: state, finding: finding, metrics: metrics }
    end

    def coverage
      inventory = @evidence.inventory
      unless inventory
        dimension("coverage", "Expected source inventory is unverified; stored Events cannot establish their own denominator.", {}, known: false)
        return
      end
      if @evidence.webpage
        members = @evidence.pages
        listed = members.count { |page| inventory[:urls].include?(page.url) }
        dimension("coverage", "#{listed}/#{members.size} known representations appear in the last complete source capture; absent counterparts remain unproven.",
          { listed_representations: listed, known_representations: members.size, inventory_observed_at: inventory[:observed_at] }, known: @evidence.fresh_inventory?)
        return
      end
      expected = @evidence.expected_urls
      acquired = @evidence.acquired_expected_urls
      missing = expected - acquired
      if missing.any? && inventory[:comparable] && inventory[:source_verified]
        add("source_urls_not_acquired", "coverage", "Source URLs have no acquired Event webpage.",
          impact: 4, affected: missing.size, denominator: expected.size,
          links: [{ label: "Inspect all missing source URLs", path: population_path("discovery_missing") },
            { label: "Inspect ResourceList evidence", path: routes.resource_list_test_website_path(site) }], observed_at: inventory[:observed_at], unit: "source_urls")
      end
      acquired_pages = site.webpages.event_pages.where(url: acquired)
      extracted_ids = Statement.where(webpage_id: acquired_pages.select(:id)).where.not(cache_refreshed: nil).distinct.pluck(:webpage_id)
      unextracted = acquired_pages.where.not(id: extracted_ids).to_a
      if unextracted.any? && inventory[:comparable] && inventory[:source_verified]
        add("source_urls_not_extracted", "coverage", "Acquired source webpages have no recorded saved extraction yet.",
          impact: 3, affected: unextracted.size, denominator: expected.size, unit: "source_urls", links: page_links(unextracted))
      end
      dimension("coverage", "#{acquired.size}/#{expected.size} eligible configured source URLs acquired in the last complete capture; this counts URLs, not bilingual Events.",
        { expected_source_urls: expected.size, acquired_source_urls: acquired.size, missing_source_urls: missing.size, acquired_without_saved_extraction: unextracted.size,
          independently_confirmed_past_urls: inventory[:urls].size - expected.size, inventory_observed_at: inventory[:observed_at],
          configuration_comparable: inventory[:comparable] }, known: @evidence.fresh_inventory?, complete_scope: @evidence.acquisition_scope_complete?)
    end

    def correctness
      requirements = @evidence.current_requirements
      { "Dates" => 4, "Title" => 3, "Location" => 3 }.each do |field, impact|
        affected = requirements.select { |_key, issues| issues.any? { |issue| issue[:field] == field } }
        next if affected.empty?
        add("missing_usable_#{field.downcase}", "correctness", "Current Events lack a usable #{field == 'Location' ? 'Location or VirtualLocation' : field} publication requirement.",
          impact: impact, affected: affected.size, denominator: requirements.size,
          links: [{ label: "Inspect all affected Event identities", path: population_path("current_requirements", population_field: field) }] +
            page_links(affected.keys.flat_map { |key| current_resolved[key] }))
      end
      @evidence.lifecycle_conflicts.each_value do |members|
        add("past_future_conflict_#{members.first.id}", "correctness", "Positive past-event evidence conflicts with future performance Dates; this Event remains current.",
          impact: 4, affected: 1, denominator: [current_resolved.size, 1].max, links: page_links(members))
      end
      usable = requirements.count { |_key, issues| issues.empty? }
      dimension("correctness", "#{usable}/#{requirements.size} assessed current, resolved Events satisfy saved publication requirements. Publisher accuracy is not independently established.",
        { publishable_requirements_met: usable, assessed_current_resolved_events: requirements.size,
          unresolved_identity_pages: @evidence.pending.values.flatten.size },
        known: requirements.any? && current_pending.empty? && @evidence.complete_sample?)
    end

    def consistency
      assessed = 0
      paired_current = 0
      @evidence.groups.each do |key, members|
        next if @evidence.historical.key?(key) || @evidence.pending.key?(key)
        if members.group_by(&:language).values.any? { |rows| rows.size > 1 }
          add("duplicate_identity_#{members.first.id}", "consistency", "Multiple same-language webpages own one Event RDF identity; inspect the join before publication.",
            impact: 5, affected: 1, denominator: current_resolved.size, integrity: true, links: page_links(members))
        end
        next unless members.map(&:language).uniq.sort == %w[en fr]
        paired_current += 1 if current_resolved.key?(key)
        values = @evidence.selected_dates(members)
        next unless values.size == members.size
        assessed += 1
        if values.uniq.size > 1
          add("bilingual_dates_#{members.first.id}", "consistency", "Independently saved EN/FR Dates disagree for this Event identity.",
            impact: 4, affected: 1, denominator: [current_resolved.size, 1].max, links: page_links(members))
        end
      end
      if current_pending.any?
        add("identity_pending", "consistency", "Acquired webpages await safe identity reconciliation; missing counterparts are not proof of an incorrect pair.",
          impact: 2, affected: current_pending.size, denominator: @evidence.current.values.flatten.size, unit: "webpages",
          links: [{ label: "Review pairing evidence", path: routes.check_pairing_website_path(site) }])
      end
      holds = @evidence.reconciliation_holds
      conflicts = holds.select { |_url, reason| reason.to_s.match?(/existing.*identit.*conflict|cross.website|unrelated owner|duplicate language|ownership.*conflict|declared language alternatives conflict/i) }
      if conflicts.any?
        add("recorded_identity_conflict", "consistency", "Reconciliation recorded a potential unsafe RDF identity association.",
          impact: 5, affected: conflicts.size, integrity: true, unit: "source_urls", observed_at: @evidence.latest_attempt&.completed_at,
          links: [{ label: "Review identity conflicts", path: routes.check_pairing_website_path(site) }])
      end
      dimension("consistency", "#{assessed} bilingual Event identities have independently saved Date evidence. #{holds.size} recorded reconciliation holds need review; holds do not deny acquisition.",
        { bilingual_identities_compared: assessed, bilingual_current_identities_paired: paired_current,
          pending_identity_pages: @evidence.pending.size, recorded_reconciliation_holds: holds.size },
        known: assessed.positive? && holds.empty? && @evidence.complete_sample?)
    end

    def currency_rows
      @currency_rows ||= StatementCurrency.rows(@evidence.pages.map(&:id))
    end

    def statement_findings
      @statement_findings ||= StatementFindings.call(rows: currency_rows, evidence: @evidence)
    end

    def date_evidence_findings
      @date_evidence_findings ||= DateEvidenceFindings.call(evidence: @evidence)
    end

    def freshness
      target = @evidence.target_seconds
      currency = StatementCurrency.summarize(currency_rows, website_id: site.id, as_of: @evidence.as_of, target: target)
      changed = currency[:source_changed_since_extraction]
      stale = currency[:extraction_age_exceeded_or_missing]
      comparable = @evidence.inventory&.fetch(:comparable)
      reason = if comparable == false
        "Configuration changed since the saved source capture; earlier results remain available but are not comparable."
      elsif changed.positive?
        "Selected non-manual extraction predates Source updates; timestamp evidence does not establish a changed DSL revision."
      elsif target.nil?
        "Observation ages are shown; no scheduled freshness target applies#{@evidence.qa? ? ' to this QA copy' : ''}."
      elsif currency[:selected_statements].zero?
        "No selected non-manual Statements in the Website-owned Source scope; there is no applicable extraction-age population."
      elsif !@evidence.fresh_inventory?
        "A current complete source capture has not been established within the configured refresh cycle."
      else
        "Source capture is within the configured refresh cycle; extraction currency is tracked separately."
      end
      dimension("freshness", reason,
        currency.merge(freshness_target_seconds: target, target_basis: target ? "configured_interval_plus_25_percent_grace" : "no_schedule_target",
          inventory_observed_at: @evidence.inventory&.fetch(:observed_at)),
        known: @evidence.fresh_inventory? && currency[:selected_statements].positive? && changed.zero? && stale == 0)
    end

    def reliability
      delivery = @evidence.webpage ? nil : delivery_expectation
      if delivery&.dig(:state) == "overdue"
        add(DeliveryExpectation::CODE, "reliability", delivery[:summary], impact: 4, affected: 1, denominator: 1,
          observed_at: delivery[:deadline], unit: "website delivery obligations", exposure_kind: "scheduled_acknowledgement_deadline",
          links: [{ label: "Inspect Artsdata messages", path: routes.messages_path(seedurl: site.seedurl) }])
      end
      attempt, success = @evidence.latest_attempt, @evidence.last_success
      if attempt&.status == "failed"
        add("latest_collection_failed", "reliability", "Latest collection/reconciliation attempt failed; last successful evidence is retained.",
          impact: 4, affected: 1, denominator: 1, observed_at: attempt.completed_at, unit: "attempts", exposure_kind: "recorded_attempt_outcome",
          links: [{ label: "Inspect discovery status", path: routes.website_path(site, anchor: "resource-list-refresh") }])
      end
      source_test = @evidence.source_diagnostic
      failed_at = source_test&.completed_at || source_test&.updated_at
      captured_at = @evidence.inventory&.fetch(:completed_at)
      if source_test&.status == "failed" && (!captured_at || failed_at >= captured_at)
        add("latest_source_diagnostic_failed", "reliability", "The latest independent source diagnostic failed; prior complete inventory evidence is retained.",
          impact: 4, affected: 1, denominator: 1, unit: "attempts", exposure_kind: "recorded_attempt_outcome", observed_at: failed_at,
          links: [{ label: "Inspect source diagnostic", path: routes.resource_list_test_website_path(site) }])
      end
      label = if attempt&.status.in?(%w[running awaiting_dates]) || source_test&.status.in?(%w[queued running])
        "Work is unfinished; a running receipt is not a successful assessment."
      elsif @evidence.qa?
        "QA copy: automatic schedules and Artsdata publication are not obligations. Recorded attempts remain inspectable."
      else
        "Collection attempts are observed separately from Artsdata delivery; queueing does not prove export success."
      end
      dimension("reliability", label,
        { latest_attempt_id: attempt&.id, latest_attempt_status: attempt&.status, latest_attempt_at: attempt&.completed_at || attempt&.created_at,
          last_success_id: success&.id, last_success_at: success&.completed_at,
          latest_source_diagnostic_id: source_test&.id, latest_source_diagnostic_status: source_test&.status,
          latest_source_diagnostic_at: source_test&.completed_at || source_test&.created_at,
          artsdata_delivery: @evidence.qa? ? "not_applicable" : "unverified", delivery_expectation: delivery }, known: false)
    end

    def next_diagnostic
      if !@evidence.webpage && site.operational_status == "inactive"
        return { label: "Inspect reactivation readiness", path: routes.website_path(site),
          reason: "Autonomous obligations are suspended. Retained findings remain available for manual refresh and readiness review." }
      end
      urgent = operational_issues.find { |issue| issue[:priority] <= 1 }
      if urgent
        return { label: "Inspect operational issue", path: urgent[:path], reason: urgent[:summary] }
      end
      # Preserve the original domain-specific drill-downs: severity is a
      # headline/triage signal, not permission to link arbitrary first examples.
      # Integrity and reviewed pairing holds outrank collection diagnostics.
      # A *confirmed failed collection* is the one severe operational failure
      # that takes precedence over ordinary missing Event field remediation.
      critical_collection = @findings.find do |item|
        item[:dimension] == "reliability" && item[:sign] == "danger" &&
          item[:code].in?(%w[latest_collection_failed latest_source_diagnostic_failed])
      end
      if @findings.any? { |item| item[:dimension] == "consistency" && item[:sign] == "stop" } ||
          @evidence.reconciliation_holds.any?
        { label: "Inspect pairing and identity evidence", path: routes.check_pairing_website_path(site),
          reason: "Review recorded pairing or identity findings before optional checks." }
      elsif critical_collection && (link = critical_collection[:links]&.first)
        { label: link[:label], path: link[:path], reason: critical_collection[:reason] }
      elsif @findings.any? { |item| item[:dimension] == "consistency" }
        { label: "Inspect pairing and identity evidence", path: routes.check_pairing_website_path(site),
          reason: "Review recorded pairing or identity findings before optional checks." }
      elsif @evidence.current_requirements.values.any?(&:any?)
        { label: "Inspect affected Event Statements", path: population_path("current_requirements"),
          reason: "Some current Events lack usable publication requirements; inspect their selected Statements." }
      elsif (finding = @findings.find { |item| item[:dimension] == "correctness" }) && (link = finding[:links]&.first)
        { label: link[:label], path: link[:path], reason: finding[:reason] }
      elsif (issue = operational_issues.first)
        { label: "Inspect operational issue", path: issue[:path], reason: issue[:summary] }
      elsif !@evidence.inventory || !@evidence.inventory[:comparable] || !@evidence.inventory[:source_verified]
        { label: "Optional: verify ResourceList inventory", path: routes.resource_list_test_website_path(site),
          reason: "No missing Events have been established. Independent source completeness remains an optional verification." }
      else
        { label: "No corrective action required", path: routes.website_path(site),
          reason: "No corrective action is indicated by inspected saved evidence." }
      end
    end
  end
end
