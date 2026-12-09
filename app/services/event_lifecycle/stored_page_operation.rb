# frozen_string_literal: true

module EventLifecycle
  # Durable bounded batches. Delivery and continuation are separate from this
  # transaction: a crash either commits the complete batch or rolls it back.
  class StoredPageOperation
    Invalid = Class.new(ArgumentError)

    def self.start!(website:, mode:, webpage_ids: nil, as_of: nil, kind: "stored_pages", refresh_cycle_id: nil)
      raise Invalid, "Unknown historical operation mode" unless mode.in?(%w[dry_run apply])
      raise Invalid, "Unknown historical operation kind" unless kind.in?(%w[stored_pages refresh_guard])
      raise Invalid, "Application must use current evidence time" if mode == "apply" && as_of
      reference = as_of || Time.current
      raise Invalid, "Invalid reference time" unless (reference.is_a?(Time) || reference.is_a?(ActiveSupport::TimeWithZone)) && reference <= Time.current + 1.second
      website.with_lock(requires_new: true) do
        if refresh_cycle_id
          raise Invalid, "Refresh cycle belongs to another Website" unless website.refresh_cycles.exists?(id: refresh_cycle_id)
          existing = website.event_lifecycle_runs.where(kind: kind).where("inputs @> ?::jsonb", JSON.generate(refresh_cycle_id: refresh_cycle_id)).order(:id).last
          return existing if existing
        end
        raise Invalid, "Enable confirmed-past handling before application" if mode == "apply" && !website.exclude_past_events?
        snapshot = Configuration.snapshot(website)
        pages = website.webpages.event_pages.public_source_urls.order(:id)
        if webpage_ids
          raise Invalid, "Candidate IDs must be distinct positive integers" unless webpage_ids.is_a?(Array) &&
            webpage_ids.all? { |id| id.is_a?(Integer) && id.positive? } && webpage_ids.uniq == webpage_ids
          raise Invalid, "Candidate IDs include missing or out-of-scope Events" unless pages.where(id: webpage_ids).count == webpage_ids.size
          pages = pages.where(id: webpage_ids)
        end
        inputs = { configuration: snapshot, inventory_scope: "stored_pages_no_absence_inference", refresh_cycle_id: refresh_cycle_id,
          reference_time_mode: as_of ? "fixed" : "live",
          webpages: pages.pluck(:id, :url, :language, :rdf_uri, :resource_list_identity_pending) }
        website.event_lifecycle_runs.create!(kind: kind, mode: mode, reference_time: reference, inputs: inputs,
          configuration_digest: Configuration.digest(snapshot), counts: empty_counts)
      end
    end

    def self.empty_counts
      %w[excluded retained held unavailable applied reopened].index_with { 0 }
    end

    def self.advance!(run_id, expected_batch: nil)
      run = EventLifecycleRun.find(run_id)
      run.website.with_lock(requires_new: true) do
        run.lock!
        return run if run.finished? || (expected_batch && expected_batch != run.batch + 1)
        return run if run.next_batch_at && run.next_batch_at > Time.current
        # Keep extraction configuration stable through assessment/application.
        run.website.sources.order(:id).lock.load
        Property.where(id: run.website.sources.select(:property_id)).order(:id).lock("FOR SHARE").load
        DslLibraryEntry.order(:id).lock("FOR SHARE").load
        unless Configuration.digest(Configuration.snapshot(run.website)) == run.configuration_digest
          run.update!(status: "stale", error_code: "configuration_changed", completed_at: Time.current, next_batch_at: nil, job_id: nil)
          return run
        end
        policy = Policy.for(run.website)
        limits = policy.configuration
        if run.batch >= limits.fetch("max_batches")
          run.update!(status: "batch_limit", completed_at: Time.current, next_batch_at: nil)
          return run
        end
        run.update!(status: "running", started_at: run.started_at || Time.current, error_code: nil, next_batch_at: nil)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        initial_cursor = run.cursor
        totals = empty_counts.merge(run.counts)
        probes = {}
        Array(run.inputs.fetch("webpages")).drop(run.cursor).first(limits.fetch("batch_size")).each do |input|
          break if Process.clock_gettime(Process::CLOCK_MONOTONIC) - started >= limits.fetch("max_batch_seconds")
          decision = assess_and_record!(run, input, probes)
          totals[decision.outcome] += 1
          totals["applied"] += 1 if decision.applied?
          totals["reopened"] += 1 if decision.applied? && decision.evidence.dig("application", "action") == "reopened"
          run.cursor += 1
        end
        status = if run.cursor == run.total then "completed"
        elsif run.cursor == initial_cursor then "no_progress"
        elsif run.batch + 1 >= limits.fetch("max_batches") then "batch_limit"
        else "waiting"
        end
        run.update!(status: status, counts: totals, batch: run.batch + 1, last_progress_at: Time.current, job_id: nil,
          next_batch_at: (Time.current + limits.fetch("continuation_seconds").seconds if status == "waiting"),
          completed_at: (Time.current unless status == "waiting"))
      end
      run
    rescue Policy::Invalid, SavedDocumentEvaluator::Invalid, Dsl::LibraryExpander::Error => error
      run&.update!(status: "stale", error_code: error.class.name, completed_at: Time.current, next_batch_at: nil)
      run || raise
    end

    def self.assess_and_record!(run, input, probes)
      id, url, language, uri, pending = input
      page = run.website.webpages.event_pages.lock("FOR UPDATE OF webpages").find_by(id: id)
      assessment = if page && [page.url, page.language, page.rdf_uri, page.resource_list_identity_pending] == [url, language, uri, pending]
        siblings = run.website.webpages.event_pages.where("webpages.rdf_uri = ? OR webpages.url = ?", uri, url).order(:id).lock("FOR UPDATE OF webpages").to_a
        Statement.where(webpage_id: siblings.map(&:id), selected_individual: true).order(:id).lock.load
        page.reload
        Assessment.call(webpage: page, as_of: run.inputs["reference_time_mode"] == "live" ? Time.current : run.reference_time,
          probes: probes, allow_new_observations: run.inputs["reference_time_mode"] == "live")
      else
        Assessment::Result.new(outcome: "held", reason: "webpage_ownership_changed_or_missing", dates: [], evidence: {})
      end
      prior = page&.attribute_in_database("archive_date")
      evidence = assessment.evidence.deep_stringify_keys
      applied = false
      outcome, reason = assessment.outcome, assessment.reason
      if run.mode == "apply" && page && outcome.in?(%w[excluded retained])
        if !Evidence.current?(evidence, at: Time.current)
          outcome, reason = "held", "evidence_expired_before_application"
        else
          applied, reason = apply!(run, page, assessment, evidence, prior)
          outcome = "held" if reason == "current_evidence_manual_or_changed_archive_requires_review"
        end
      end
      run.decisions.create!(webpage: page, original_webpage_id: id, url: url, language: language, rdf_uri: uri,
        outcome: outcome, reason: reason, evidence: evidence, prior_archive_date: prior,
        new_archive_date: page&.attribute_in_database("archive_date"), applied: applied)
    end
    private_class_method :assess_and_record!

    def self.apply!(run, page, assessment, evidence, prior)
      if assessment.outcome == "excluded"
        return [false, "already_archived_not_adopted"] if prior && prior <= Time.current
        archived_at = Time.current - 1.second
        # Only the archival field changes. Avoid initializer defaults and Date
        # Statement callbacks; selected Statements and identities stay untouched.
        page.update_columns(archive_date: archived_at, updated_at: Time.current)
        evidence["application"] = { action: "archived", run_id: run.id, prior_archive_date: prior&.iso8601(6),
          archive_date: archived_at.iso8601(6), webpage_updated_at: page.updated_at.iso8601(6) }.stringify_keys
        receipt = run.website.resource_list_exclusions.find_or_initialize_by(url: page.url)
        evidence["prior_exclusion_receipt"] = receipt.attributes if receipt.persisted?
        receipt.update!(language: page.language, reason: "past_event", configuration_digest: ResourceLists::DiscoveryConfiguration.digest(run.website),
          checked_at: Time.current, retry_at: Time.current + Policy.for(run.website).configuration.fetch("confirmed_recheck_days").days,
          evidence: evidence)
        [true, assessment.reason]
      elsif prior && prior <= Time.current
        owner = EventLifecycleDecision.joins(:event_lifecycle_run).where(webpage_id: page.id, applied: true,
          event_lifecycle_runs: { website_id: run.website_id }).order(id: :desc).first
        receipt = run.website.resource_list_exclusions.find_by(url: page.url)
        token = owner&.evidence&.dig("application")
        intact = owner&.outcome == "excluded" && owner.new_archive_date == prior && owner.rdf_uri == page.rdf_uri && owner.url == page.url &&
          token && token["action"] == "archived" && token["webpage_updated_at"] == page.updated_at.iso8601(6) &&
          receipt&.evidence&.dig("application", "run_id") == owner.event_lifecycle_run_id
        unless intact
          evidence["application"] = { "action" => "review_manual_or_changed_archive" }
          return [false, "current_evidence_manual_or_changed_archive_requires_review"]
        end
        restore = owner.prior_archive_date
        restore = Time.zone.parse(assessment.dates.max[0, 10]).end_of_day if restore && restore <= Time.current
        evidence["application"] = { "action" => "reopened", "owner_decision_id" => owner.id,
          "prior_exclusion_receipt" => receipt.attributes }
        page.update_columns(archive_date: restore, updated_at: Time.current)
        receipt.destroy!
        digest = ResourceLists::DiscoveryConfiguration.digest(run.website)
        date_row = run.website.resource_list_date_evidences.find_or_initialize_by(url: page.url)
        date_row.update!(language: page.language, status: "dated", dates: assessment.dates, checked_at: Time.current,
          configuration_digest: digest, evidence: evidence)
        [true, assessment.reason]
      else
        [false, assessment.reason]
      end
    end
    private_class_method :apply!
  end
end
