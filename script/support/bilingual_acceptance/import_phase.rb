#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "json"
require "optparse"
require_relative "inputs"
require_relative "network_guard"
options = {}
OptionParser.new do |parser|
  parser.on("--dates-recipe") { options[:dates_recipe] = true }
  parser.on("--inputs DIRECTORY") { |v| options[:inputs] = v }
  parser.on("--output DIRECTORY") { |v| options[:output] = v }
end.parse!
raise "Disposable acceptance work DB required" unless ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV", "").match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_work\z/)
raise "Development only" unless ENV["RAILS_ENV"] == "development"
File.umask(0o077)
inputs = BilingualAcceptance::Inputs.new(directory: options.fetch(:inputs)).verify!
BilingualAcceptance::NetworkGuard.install!
require_relative "../../../config/environment"
require_relative "graph"
require_relative "cache"
require_relative "extraction"
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
ENV["REPLAY_FETCH"] = "1"
cache = BilingualAcceptance::Cache.new(rows: inputs.each_cache.to_a)
extractor = BilingualAcceptance::Extraction.new(cache: cache)
# Count actual Event Dates probes, not sitemap reads or cached receipt lookups.
# This is deliberately full-population evidence; no archive-date shortcut is
# allowed to decide which candidate is old.
probe_counts = Hash.new(0)
probe = Object.new
probe.define_singleton_method(:call) do |**arguments|
  probe_counts[arguments.fetch(:candidate).discovered_url] += 1
  ResourceLists::EventDatesProbe.call(**arguments)
rescue BilingualAcceptance::MissingEvidence, BilingualAcceptance::NetworkGuard::Blocked
  raise ArgumentError, "Historical candidate evidence unavailable; not empty Dates or past proof"
end
report = { "status" => "INCONCLUSIVE", "scope" => "disposable_FR_only_recorded_snapshot_import_trial", "network_attempts" => BilingualAcceptance::NetworkGuard.attempts }
site = Website.find_by!(seedurl: "placedesarts-com")
initial_pages = site.webpages.order(:id).pluck(:id, :rdf_uri, :url, :language, :archive_date)
initial_sources = site.sources.order(:id).map(&:attributes)
initial_statements = Statement.where(webpage_id: site.webpages).order(:id).pluck(:id, :cache, :manual, :status, :selected_individual)
Distillator::FetchReplay.with_loader(extractor.method(:loader)) do
  ActiveRecord::Base.transaction(requires_new: true) do
    begin
      if options[:dates_recipe]
        site.sources.joins(:property).where(selected: true, properties: { label: "Dates" }).update_all(algorithm_value: ResourceLists::PlaceDesArtsRecipe::DATES_DSL)
      end
      report["dates_algorithm"] = options[:dates_recipe] ? "row_scoped_recipe" : "original_selected_source"
      lists = Distillator::TransitionEventInventory.list_pages(site.id).order(:id).to_a
      site.update!(default_language: "fr", auto_pair_events: false, exclude_past_events: true,
        resource_list_refresh_plan: lists.to_h { |page| [page.id.to_s, { "mode" => "single" }] }.merge("__language_mode" => "single"))
      runs = []
      run = nil
      15.times do
        run = ResourceLists::CoordinatedRefresh.call(website: site, probe: probe)
        runs << { "status" => run.status, "fresh_probe_count" => run.details["fresh_probe_count"], "checked_count" => run.details["checked_count"] }
        ActiveJob::Base.queue_adapter.enqueued_jobs.clear
        break unless run.status == "awaiting_dates"
      end
      report["historical_cold"] = { "event_probe_calls" => probe_counts.values.sum,
        "distinct_event_urls_probed" => probe_counts.size, "exclusion_receipts" => site.resource_list_exclusions.count,
        "positive_marker_receipts" => site.resource_list_exclusions.count { |receipt| receipt.evidence["past_event"].present? },
        "continuations" => runs.size }
      report["continuations"] = runs
      report["ordinary_import_status"] = run&.status
      report["exclusions"] = site.resource_list_exclusions.count
      report["held_candidates"] = run.details.fetch("held_candidates", {}).size
      report["review_holds"] = run.details.fetch("held_candidates", {})
      report["discovery_population"] = run.details.dig("snapshot", "candidates")&.size
      report["confirmed_past_evidence"] = site.resource_list_exclusions.order(:url).map { |receipt| receipt.attributes.slice("url", "language", "evidence", "retry_at") }
      evidence = site.resource_list_date_evidences.to_a
      unknown_urls = evidence.select { |item| item.status == "unavailable" || (item.status == "undated" && item.evidence["past_event"].blank?) }.map(&:url)
      report["unknown_dates_not_excluded"] = site.resource_list_exclusions.where(url: unknown_urls).none? ? "PASS" : "FAIL"
      report["only_positive_markers_excluded"] = site.resource_list_exclusions.all? { |item| item.evidence["past_event"].present? } ? "PASS" : "FAIL"
      old_ids = initial_pages.map(&:first)
      report["existing_event_identities_retained"] = site.webpages.where(id: old_ids).order(:id).pluck(:id, :rdf_uri, :url, :language) == initial_pages.map { |row| row.first(4) } ? "PASS" : "FAIL"
      old_event_statement_ids = Statement.where(webpage_id: site.webpages.event_pages.where(id: old_ids)).pluck(:id)
      saved = initial_statements.select { |row| old_event_statement_ids.include?(row.first) }
      report["existing_event_statement_history_preserved"] = Statement.where(id: old_event_statement_ids).order(:id).pluck(:id, :cache, :manual, :status, :selected_individual) == saved ? "PASS" : "FAIL"
      if run.status.in?(%w[imported imported_with_issues])
        count = site.webpages.count
        cold_counts = probe_counts.dup
        original_exclusions = site.resource_list_exclusions.order(:url).pluck(:url)
        repeated = ResourceLists::CoordinatedRefresh.call(website: site, probe: probe)
        warm_urls = probe_counts.select { |url, calls| calls > cold_counts.fetch(url, 0) }.keys
        warm_calls = probe_counts.sum { |url, calls| calls - cold_counts.fetch(url, 0) }
        unchanged_receipts = site.resource_list_exclusions.order(:url).pluck(:url) == original_exclusions
        report["historical_warm"] = { "event_probe_calls" => warm_calls,
          "distinct_event_urls_probed" => warm_urls.size,
          "reused_exclusion_receipts" => original_exclusions.size,
          "excluded_urls_not_reprobed" => (warm_urls & original_exclusions).empty? ? "PASS" : "FAIL",
          "exclusion_population_preserved" => unchanged_receipts ? "PASS" : "FAIL" }
        report["idempotent_repeat"] = site.webpages.count == count && repeated.status.in?(%w[imported imported_with_issues]) ? "PASS" : "FAIL"
        receipt = site.resource_list_exclusions.order(:id).first
        if receipt
          previous_check = receipt.checked_at
          receipt.update!(retry_at: 1.second.ago)
          ResourceLists::CoordinatedRefresh.call(website: site, probe: probe)
          report["expired_receipt_rechecked"] = receipt.reload.checked_at > previous_check ? "PASS" : "FAIL"
          report["historical_warm"]["expired_receipt_rechecked"] = report["expired_receipt_rechecked"]
          page = site.webpages.event_pages.find_by(url: receipt.url)
          if page
            url = page.url
            page.destroy!
            ResourceLists::CoordinatedRefresh.call(website: site, probe: probe)
            report["receipt_prevents_reappearance_after_disposable_deletion"] = site.webpages.where(url: url).none? ? "PASS" : "FAIL"
            report["historical_warm"]["deleted_old_url_does_not_reappear"] = report["receipt_prevents_reappearance_after_disposable_deletion"]
          end
        end
      end
    rescue BilingualAcceptance::MissingEvidence, BilingualAcceptance::NetworkGuard::Blocked => error
      report["reason"] = "historical_input_missing_or_unrecorded_request_blocked"
      report["error_class"] = error.class.name
    rescue StandardError => error
      report["reason"] = "ordinary_import_stopped_before_acceptance"
      report["error_class"] = error.class.name
    end
    raise ActiveRecord::Rollback
  end
end
report["trial_rolled_back"] = site.webpages.order(:id).pluck(:id, :rdf_uri, :url, :language, :archive_date) == initial_pages &&
  Statement.where(webpage_id: site.webpages).order(:id).pluck(:id, :cache, :manual, :status, :selected_individual) == initial_statements ? "PASS" : "FAIL"
report["sources_rolled_back"] = site.sources.order(:id).map(&:attributes) == initial_sources ? "PASS" : "FAIL"
report["historical_acceptance"] = if report["historical_cold"] && report["historical_warm"]
  checks = %w[unknown_dates_not_excluded only_positive_markers_excluded existing_event_identities_retained
    existing_event_statement_history_preserved idempotent_repeat trial_rolled_back sources_rolled_back
    expired_receipt_rechecked receipt_prevents_reappearance_after_disposable_deletion]
  checks.all? { |name| report[name] == "PASS" } &&
    %w[excluded_urls_not_reprobed exclusion_population_preserved].all? { |name| report["historical_warm"][name] == "PASS" } ? "PASS" : "FAIL"
else
  "INCONCLUSIVE"
end
FileUtils.mkdir_p(options.fetch(:output), mode: 0o700)
File.write(File.join(options.fetch(:output), "import-trial.json"), JSON.pretty_generate(report) + "\n")
puts JSON.generate(report.except("continuations", "confirmed_past_evidence", "review_holds"))
