#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "optparse"
require "csv"
require_relative "network_guard"
options = {}
OptionParser.new do |p|
  p.on("--inputs PATH") { |v| options[:inputs] = v }
  p.on("--output PATH") { |v| options[:output] = v }
  p.on("--supplement PATH") { |v| options[:supplement] = v }
  p.on("--image-evidence PATH") { |v| options[:image_evidence] = v }
  p.on("--capture-only") { options[:capture_only] = true }
end.parse!
raise "Disposable QA work database required" unless ENV["RAILS_ENV"] == "development" && ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV", "").match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_work\z/)
BilingualAcceptance::NetworkGuard.install!
require_relative "../../../config/environment"
require_relative "inputs"
require_relative "cache"
require_relative "graph"
require_relative "extraction"
require_relative "qa_trial"
require_relative "primary_key_audit"
File.umask(0o077)
FileUtils.mkdir_p(options.fetch(:output), mode: 0o700)
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
ENV["REPLAY_FETCH"] = "1"
inputs = BilingualAcceptance::Inputs.new(directory: options.fetch(:inputs)).verify!
site = Website.find_by!(seedurl: "placedesartstest-com")
raise "Wrong QA copy" unless site.id == 587 && site.test_copy_of_website_id == 114
pages = site.webpages.event_pages.order(:id).to_a
raise "Unexpected immutable EN inventory" unless pages.size == 964 && pages.all? { |p| p.language == "en" } && pages.map(&:rdf_uri).uniq.size == 964
lists = site.webpages.joins(:rdfs_class).where(rdfs_classes: { name: "ResourceList" }).order(:id).to_a
rows = (pages + lists).filter_map do |page|
  key = Distillator::WringerUrlKey.call(page.url).uri_key
  scoped = Distillator::QaFetchIsolation.cache_key(uri_key: key, website_id: site.id)
  row = Distillator::FetchCache.find_by(uri_key: scoped)
  next unless row
  { "uri" => key, "html" => row.html, "http_response_code" => row.http_response_code.to_s,
    "scrape_date" => row.scrape_date&.iso8601, "successful_refresh" => row.successful_refresh&.iso8601,
    "cache_origin" => "immutable_english_qa_snapshot", "record_id" => row.id, "scoped_key" => scoped }
end
File.write(File.join(options[:output], "private-qa-cache.json"), JSON.generate(rows))
raise "Candidate CSV checksum mismatch" unless Digest::SHA256.file(File.join(options[:inputs], "place_des_arts_sitemap_pair_candidates_2026-12-01.csv")).hexdigest == "2b84badd7acda5bdaf94dbacf28e4e00ab7326e86678ca1a3118488395a1bec7"
candidates = CSV.read(File.join(options[:inputs], "place_des_arts_sitemap_pair_candidates_2026-12-01.csv"), headers: true, encoding: "bom|utf-8").map(&:to_h)
raise "Candidate count mismatch" unless candidates.size == 962
base_rows = inputs.each_cache.to_a
supplement = options[:supplement] ? JSON.parse(File.read(options[:supplement])) : []
# Primary immutable QA body wins; supplement fills absent/empty records only.
cache = BilingualAcceptance::Cache.new(rows: rows + base_rows, fallback_rows: supplement)
extractor = BilingualAcceptance::Extraction.new(cache: cache)
probe = lambda do |**args|
  ResourceLists::EventDatesProbe.call(**args)
rescue BilingualAcceptance::MissingEvidence, BilingualAcceptance::NetworkGuard::Blocked
  raise ArgumentError, "Missing independent document; cannot infer empty Dates"
end
report = { "format_version" => 1, "scope" => "bounded_real_pair_acceptance", "status" => "INCONCLUSIVE",
  "qa_inventory" => { "event_pages" => pages.size, "languages" => pages.map(&:language).tally,
    "identities" => pages.map(&:rdf_uri).uniq.size, "cached_event_bodies" => rows.count { |r| r["html"].present? } - lists.size },
  "candidate_count" => candidates.size, "network_attempts" => BilingualAcceptance::NetworkGuard.attempts }
urls = rows.select { |r| r["html"].to_s.lstrip.start_with?("<?xml") }.flat_map do |row|
  Nokogiri::XML(row["html"]).xpath("//*[local-name()='url']/*[local-name()='loc']").map(&:text)
end
report["qa_inventory"]["xml_comparison"] = { "xml_count" => urls.size, "missing_from_xml" => pages.map(&:url) - urls,
  "extra_in_xml" => urls - pages.map(&:url), "duplicates" => urls.tally.select { |_, n| n > 1 } }
# Independently audit primary image-set keys from immutable XML captures.
# Expected CSV pairs are an oracle only, never input to candidate generation.
image_audit = if options[:image_evidence]
  BilingualAcceptance::PrimaryKeyAudit.from_evidence(path: options[:image_evidence], oracle: candidates)
else
  BilingualAcceptance::PrimaryKeyAudit.from_xml(documents: rows + base_rows, oracle: candidates)
end
File.write(File.join(options[:output], "qa-primary-keys.json"), JSON.pretty_generate(image_audit) + "\n")
report["primary_key_audit"] = image_audit.except("pairs", "ambiguous", "wrong")
File.write(File.join(options[:output], "qa-inventory.json"), JSON.pretty_generate(report))
if options[:capture_only]
  puts JSON.generate(report.except("network_attempts"))
  exit
end
date_source = site.sources.joins(:property).find_by!(selected: true, properties: { label: "Dates" })
legacy = date_source.dup
improved = date_source.dup
improved.algorithm_value = ResourceLists::PlaceDesArtsRecipe::DATES_DSL
report["actual_selected_dates_source"] = { "id" => date_source.id, "sha256" => Digest::SHA256.hexdigest(date_source.algorithm_value),
  "recipe_sha256" => Digest::SHA256.hexdigest(improved.algorithm_value) }
dates_path = File.join(options[:output], "qa-dates.json")
results = File.exist?(dates_path) ? JSON.parse(File.read(dates_path)) : []
raise "Saved Dates evidence does not match this source" unless results.all? { |r| r.dig("after", "source_sha256").nil? || r.dig("after", "source_sha256") == Digest::SHA256.hexdigest(improved.algorithm_value) }
Distillator::FetchReplay.with_loader(extractor.method(:loader)) do
  pages.each do |page|
    next if results.any? { |r| r["url"] == page.url }
    results << { "url" => page.url, "identity" => page.rdf_uri,
      "before" => extractor.probe(page: page, source: legacy), "after" => extractor.probe(page: page, source: improved) }
  end
  File.write(File.join(options[:output], "qa-dates.json"), JSON.generate(results))
  report["dates"] = %w[before after].to_h { |name| [name, results.map { |r| r[name]["dates_status"] || (r[name]["fingerprint_status"] == "PASS" ? "dated" : r[name]["status"]) }.tally] }
  pair_path = File.join(options[:output], "qa-pairs.json")
  pair_rows = File.exist?(pair_path) ? JSON.parse(File.read(pair_path)) : []
  candidates.each do |candidate|
    next if pair_rows.any? { |r| r["en"] == candidate["english_url"] && r["fr"] == candidate["french_url"] }
    en, fr = candidate.values_at("english_url", "french_url")
    en_row, fr_row = cache.row_for(en), cache.row_for(fr)
    link = ResourceLists::PairedEventLinkAudit.call(urls: { en: en, fr: fr }, html_by_language: { en: en_row&.fetch("html"), fr: fr_row&.fetch("html") })
    en_result = results.find { |r| r["url"] == en }&.fetch("after")
    fr_page = Webpage.new(website: site, rdfs_class: pages.first.rdfs_class, url: fr, language: "fr", rdf_uri: pages.find { |p| p.url == en }&.rdf_uri)
    fr_result = extractor.probe(page: fr_page, source: improved)
    dates_equal = en_result && en_result["fingerprint_status"] == "PASS" && fr_result["fingerprint_status"] == "PASS" && en_result["fingerprint"] == fr_result["fingerprint"]
    past = [en, fr].any? { |url| cache.lookup(url)["positive_past_marker"].present? }
    pair_rows << { "en" => en, "fr" => fr, "identity" => fr_page.rdf_uri, "link_status" => link.status, "link_reasons" => link.reasons,
      "en_dates" => en_result, "fr_dates" => fr_result, "equal_independent_dates" => dates_equal == true, "positive_past_marker" => past,
      "eligible" => dates_equal && link.status == "verified_reciprocal_links" && !past && fr_page.rdf_uri.present? }
    File.write(pair_path, JSON.generate(pair_rows)) if pair_rows.size % 25 == 0
  end
  File.write(File.join(options[:output], "qa-pairs.json"), JSON.generate(pair_rows))
  report["pairs"] = { "link_statuses" => pair_rows.map { |r| r["link_status"] }.tally, "eligible" => pair_rows.count { |r| r["eligible"] } }
  cohort = pair_rows.select { |r| r["eligible"] }.sort_by { |r| r["fr"] }.first(150)
  report["lifecycle"] = BilingualAcceptance::QaTrial.new(site: site, cache: cache, probe: probe, output: options[:output]).call(cohort: cohort, all_pairs: pair_rows)

  # Exercise the actual optional Pairing Key List Source, not merely the
  # offline image grouping. Select the cohort using image-derived pairs;
  # independently verified publisher links and full Event Dates remain gates.
  if options[:image_evidence]
    # The independent evidence file is a diagnostic, not an alternative
    # ResourceList input. Confirm its proposed image pairs against the actual
    # saved XML that the importer will execute before constructing the cohort.
    # Retain every discrepancy explicitly: a missing XML key cannot be
    # silently converted into pairing authority or a passing full audit.
    replay_audit = BilingualAcceptance::PrimaryKeyAudit.from_xml(documents: rows + base_rows, oracle: candidates)
    agreement = BilingualAcceptance::PrimaryKeyAudit.replay_agreement(
      independent_pairs: image_audit.fetch("pairs"), replay_pairs: replay_audit.fetch("pairs"))
    eligible = pair_rows.select { |row| row["eligible"] }.index_by { |row| [row["en"], row["fr"]] }
    image_cohort = agreement.fetch("agreed").filter_map { |pair| eligible[[pair.fetch("en"), pair.fetch("fr")]] }
      .sort_by { |row| row.fetch("fr") }.first(150)
    report["image_key_replay_agreement"] = {
      "status" => agreement.fetch("not_reproduced").empty? ? "PASS" : "INCONCLUSIVE",
      "independent_unique_pairs" => image_audit.fetch("pairs").size,
      "replay_unique_pairs" => replay_audit.fetch("pairs").size,
      "agreed_unique_pairs" => agreement.fetch("agreed").size,
      "not_reproduced" => agreement.fetch("not_reproduced"),
      "replay_audit_status" => replay_audit.fetch("status")
    }
    report["image_key_lifecycle"] = BilingualAcceptance::QaTrial.new(
      site: site, cache: cache, probe: probe, output: File.join(options[:output], "image-key-lifecycle"),
      image_key_mode: true).call(cohort: image_cohort, all_pairs: pair_rows)
    report["image_key_lifecycle"]["image_matched_verified_eligible"] = image_cohort.size
  end
end
report["status"] = report.dig("lifecycle", "status") || "INCONCLUSIVE"
if options[:image_evidence]
  primary = report.dig("primary_key_audit", "status")
  trial = report.dig("image_key_lifecycle", "status")
  report["status"] = if primary == "FAIL" || trial == "FAIL"
    "FAIL"
  elsif report["status"] == "PASS" && primary == "PASS" && trial == "PASS" &&
      report.dig("image_key_replay_agreement", "status") == "PASS"
    "PASS"
  else
    "INCONCLUSIVE"
  end
end
File.write(File.join(options[:output], "qa-report.json"), JSON.pretty_generate(report) + "\n")
puts JSON.generate(report.except("network_attempts"))
