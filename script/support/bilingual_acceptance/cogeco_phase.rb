#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "optparse"
require_relative "network_guard"
options = {}
OptionParser.new do |p|
  p.on("--inputs PATH") { |v| options[:inputs] = v }
  p.on("--output PATH") { |v| options[:output] = v }
  p.on("--calendars PATH") { |v| options[:calendars] = v }
  p.on("--supplement PATH") { |v| options[:supplement] = v }
end.parse!
raise "Disposable acceptance database required" unless ENV["RAILS_ENV"] == "development" && ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV", "").match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_work\z/)
BilingualAcceptance::NetworkGuard.install!
require_relative "../../../config/environment"
require_relative "inputs"
require_relative "cache"
require_relative "graph"
require_relative "extraction"
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
ENV["REPLAY_FETCH"] = "1"
inputs = BilingualAcceptance::Inputs.new(directory: options.fetch(:inputs)).verify!
cache = BilingualAcceptance::Cache.new(rows: inputs.each_cache.to_a,
  fallback_rows: JSON.parse(File.read(options.fetch(:supplement))))
extractor = BilingualAcceptance::Extraction.new(cache: cache)
site = Website.find_by!(seedurl: "amphitheatrecogeco-com")
graph = BilingualAcceptance::Graph.new(nodes: inputs.graph(site.seedurl), site: site.seedurl)
accounts = cache.account(graph)
Distillator::FetchReplay.with_loader(extractor.method(:loader)) do
  accounts.each do |row|
    row["independent_extraction"] = extractor.for_event(website: site, identity: row["identity"], documents: row["languages"])
    source = site.sources.joins(:property).find_by!(selected: true, properties: { label: "Dates" }).dup
    source.algorithm_value = ResourceLists::CogecoRecipe::DATES_DSL
    row["improved_dates"] = row["languages"].to_h do |lang, coverage|
      documents = coverage["documents"].select { |d| d["status"] == "PASS" && d["declared_language"] == lang }.uniq { |d| d["url"] }
      value = if documents.one?
        page = Webpage.new(website: site, language: lang, url: documents.first["url"], rdf_uri: row["identity"], rdfs_class: source.property.rdfs_class)
        extractor.probe(page: page, source: source)
      else
        { "status" => "INCONCLUSIVE", "reason" => "independent_document_missing" }
      end
      [lang, value]
    end
    urls = row["languages"].transform_values { |coverage| coverage["documents"].select { |d| d["status"] == "PASS" }.map { |d| d["url"] }.uniq }
    if urls.values.all?(&:one?)
      own = urls.transform_values(&:first)
      audit = ResourceLists::PairedEventLinkAudit.call(urls: own, html_by_language: own.transform_values { |url| cache.row_for(url)["html"] })
      row["publisher_link_audit"] = { "status" => audit.status, "reasons" => audit.reasons }
    else
      row["publisher_link_audit"] = { "status" => "INCONCLUSIVE", "reason" => "independent_counterpart_document_missing_or_unusable" }
    end
  end
end
File.write(File.join(options[:output], "cogeco-independent-evidence.json"), JSON.pretty_generate(accounts))
report = { "status" => "INCONCLUSIVE", "frozen_identities" => accounts.size,
  "publisher_links" => accounts.map { |r| r.dig("publisher_link_audit", "status") }.tally,
  "coverage" => %w[fr en].to_h { |lang| [lang, accounts.map { |r| r.dig("languages", lang, "classification") }.tally] },
  "extraction" => %w[fr en].to_h { |lang| [lang, BilingualAcceptance::Extraction::PROPERTIES.to_h { |prop| [prop, accounts.map { |r| r.dig("independent_extraction", lang, prop, "fingerprint_status") || r.dig("independent_extraction", lang, prop, "status") }.tally] }] },
  "network_attempts" => BilingualAcceptance::NetworkGuard.attempts,
  "reason" => "No operational pairing acceptance without independently usable own-language evidence" }
report["dates_before_after"] = ["independent_extraction", "improved_dates"].to_h do |phase|
  ready = accounts.select { |row| %w[fr en].all? { |lang| (phase == "improved_dates" ? row.dig(phase, lang) : row.dig(phase, lang, "Dates"))["fingerprint_status"] == "PASS" } }
  equal = ready.count do |row|
    left = phase == "improved_dates" ? row.dig(phase, "fr") : row.dig(phase, "fr", "Dates")
    right = phase == "improved_dates" ? row.dig(phase, "en") : row.dig(phase, "en", "Dates")
    left["fingerprint"] == right["fingerprint"]
  end
  [phase, { "comparable" => ready.size, "equal" => equal, "different" => ready.size - equal }]
end
if options[:calendars]
  calendar_rows = JSON.parse(File.read(options[:calendars]))
  report["calendar_observations"] = calendar_rows.map do |row|
    url = CGI.unescape(row["uri"])
    language = url.include?("/en/") ? "en" : "fr"
    page = URI.decode_www_form(URI(url).query).to_h.fetch("p").to_i
    ResourceLists::CogecoSnapshotValidation.call(language: language, page: page, html: row["html"])
  end
end
File.write(File.join(options[:output], "cogeco-report.json"), JSON.pretty_generate(report))
puts JSON.generate(report)
