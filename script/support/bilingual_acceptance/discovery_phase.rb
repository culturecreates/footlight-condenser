#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "json"
require "optparse"
require_relative "inputs"
require_relative "network_guard"
options = {}
OptionParser.new do |parser|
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
report = { "sites" => {}, "network_attempts" => BilingualAcceptance::NetworkGuard.attempts }
Distillator::FetchReplay.with_loader(extractor.method(:loader)) do
  BilingualAcceptance::Inputs::RDF.each_key do |seedurl|
    site = Website.find_by!(seedurl: seedurl)
    lists = Distillator::TransitionEventInventory.list_pages(site.id).order(:id).to_a
    config = lists.to_h { |page| [page.id.to_s, { "mode" => "single" }] }
    evidence = { "status" => "INCONCLUSIVE", "recorded_lists" => lists.map { |page| { "id" => page.id, "language" => page.language, "url" => page.url, "cache" => cache.lookup(page.url).except("alternates") } },
      "limitations" => ["Only recorded configured lists are examined; no current whole-site completeness is claimed", "Replay cannot authorize live exclusion or publication"] }
    ActiveRecord::Base.transaction(requires_new: true) do
      begin
        plan = ResourceLists::DynamicDiscoveryPlan.parse(website: site, raw: config)
        snapshot = ResourceLists::DynamicDiscovery.call(website: site, plan: plan, fetch_mode: :replay)
        data = snapshot.to_h
        evidence["collector_status"] = snapshot.status
        evidence["candidates"] = snapshot.candidates.size
        evidence["errors"] = snapshot.errors
        evidence["candidate_language_counts"] = snapshot.candidates.map(&:language).tally
        evidence["positively_marked_past_candidates"] = snapshot.candidates.count { |item| cache.lookup(item.fetch_url)["positive_past_marker"] }
        File.write(File.join(options.fetch(:output), "#{seedurl}-recorded-resource-list.json"), JSON.pretty_generate(data) + "\n")
        if snapshot.status == "complete_capture"
          second = ResourceLists::DynamicDiscovery.call(website: site, plan: plan, fetch_mode: :replay)
          first_keys = snapshot.candidates.map { |item| [item.language, item.discovered_url, item.proposed_rdf_uri] }
          second_keys = second.candidates.map { |item| [item.language, item.discovered_url, item.proposed_rdf_uri] }
          evidence["replay_inventory_idempotent"] = first_keys == second_keys ? "PASS" : "FAIL"
        end
      rescue BilingualAcceptance::MissingEvidence
        evidence["reason"] = "recorded_calendar_document_unavailable"
      rescue BilingualAcceptance::NetworkGuard::Blocked
        evidence["reason"] = "unrecorded_network_or_process_blocked"
      rescue StandardError => error
        evidence["reason"] = "configured_calendar_not_accepted"
        evidence["error_class"] = error.class.name
      end
      raise ActiveRecord::Rollback
    end
    report["sites"][seedurl] = evidence
  end
end
File.write(File.join(options.fetch(:output), "discovery.json"), JSON.pretty_generate(report) + "\n")
puts JSON.generate(report["sites"].transform_values { |value| value.slice("status", "collector_status", "candidates", "reason", "replay_inventory_idempotent") })
