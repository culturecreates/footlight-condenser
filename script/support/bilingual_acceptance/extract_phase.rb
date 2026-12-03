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
supplement = File.join(options.fetch(:output), "original/private-condenser-cache.json")
fallback = File.exist?(supplement) ? JSON.parse(File.read(supplement)) : []
cache = BilingualAcceptance::Cache.new(rows: inputs.each_cache.to_a, fallback_rows: fallback)
extractor = BilingualAcceptance::Extraction.new(cache: cache)
report = { "sites" => {}, "network_attempts" => BilingualAcceptance::NetworkGuard.attempts }
Distillator::FetchReplay.with_loader(extractor.method(:loader)) do
  BilingualAcceptance::Inputs::RDF.each_key do |seedurl|
    website = Website.find_by!(seedurl: seedurl)
    graph = BilingualAcceptance::Graph.new(nodes: inputs.graph(seedurl), site: seedurl)
    accounts = cache.account(graph)
    accounts.each do |row|
      stored = website.webpages.event_pages.where(rdf_uri: [row["identity"], row["identity"].sub(BilingualAcceptance::Graph::PREFIX, "footlight:")])
      row["population_reconciliation"] = { "status" => stored.exists? ? "PASS" : "INCONCLUSIVE", "stored_pages" => stored.count }
      row.fetch("languages").each do |language, coverage|
        next if coverage["status"] == "PASS"
        alternatives = stored.where(language: language).map { |page| cache.lookup(page.url).merge("identity_basis" => "stored_condenser_identity") }
        valid = alternatives.select { |item| item["status"] == "PASS" && item["declared_language"] == language }
        if valid.one?
          coverage["documents"] = valid
          coverage["status"] = "PASS"
          coverage["classification"] = valid.first["classification"]
        end
      end
      evidence = extractor.for_event(website: website, identity: row.fetch("identity"), documents: row.fetch("languages"))
      row["independent_extraction"] = evidence
      ready = %w[fr en].all? { |language| evidence.fetch(language).values.all? { |item| item["status"] == "PASS" && item["fingerprint_status"] == "PASS" } }
      row["independent_fingerprint"] = if ready
        equal = BilingualAcceptance::Extraction::PROPERTIES.all? { |property| evidence.dig("fr", property, "fingerprint") == evidence.dig("en", property, "fingerprint") }
        { "status" => equal ? "PASS" : "FAIL", "reason" => equal ? "own_page_composite_fingerprints_equal" : "independent_composite_mismatch" }
      else
        { "status" => "INCONCLUSIVE", "reason" => "independent_language_document_or_property_evidence_missing" }
      end
    end
    File.write(File.join(options.fetch(:output), "#{seedurl}-identities.json"), JSON.pretty_generate(accounts) + "\n")
    report["sites"][seedurl] = {
      "pairs" => accounts.map { |row| row.dig("independent_fingerprint", "status") }.tally,
      "extraction" => %w[fr en].to_h { |language| [language, BilingualAcceptance::Extraction::PROPERTIES.to_h { |property| [property, accounts.map { |row| row.dig("independent_extraction", language, property, "status") }.tally] }] },
      "language_coverage" => %w[fr en].to_h { |language| [language, accounts.map { |row| row.dig("languages", language, "classification") }.tally] }
    }
  end
end
File.write(File.join(options.fetch(:output), "extraction.json"), JSON.pretty_generate(report) + "\n")
puts JSON.generate(report["sites"])
