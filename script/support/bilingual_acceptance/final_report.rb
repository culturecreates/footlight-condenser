#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "optparse"
require "json"
require "active_support/all"
require_relative "inputs"
require_relative "graph"
options = {}
OptionParser.new do |p|
  p.on("--inputs PATH") { |v| options[:inputs] = v }
  p.on("--previous PATH") { |v| options[:previous] = v }
  p.on("--output PATH") { |v| options[:output] = v }
end.parse!
inputs = BilingualAcceptance::Inputs.new(directory: options.fetch(:inputs)).verify!
output = options.fetch(:output)
previous = options.fetch(:previous)
read = ->(path) { JSON.parse(File.read(path)) }
original = read.call(File.join(previous, "original/snapshot.json"))
current = read.call(File.join(output, "migrated/snapshot.json"))
report = { "format_version" => 2, "status" => "INCONCLUSIVE", "input_manifest" => inputs.manifest,
  "baseline_code" => "b47f884bf5bacc357636777db2e6b154beeeba78" }
report["sites"] = inputs.class::RDF.to_h do |site, _|
  frozen = BilingualAcceptance::Graph.new(nodes: inputs.graph(site), site: site)
  before = BilingualAcceptance::Graph.new(nodes: read.call(File.join(previous, "original/#{site}-generated.json")), site: site)
  after = BilingualAcceptance::Graph.new(nodes: read.call(File.join(output, "migrated/#{site}-generated.json")), site: site)
  deltas = { "frozen_vs_original" => frozen.compare(before), "frozen_vs_final" => frozen.compare(after), "original_vs_final" => before.compare(after) }
  File.write(File.join(output, "#{site}-final-rdf-differences.json"), JSON.pretty_generate(deltas))
  initial = original.fetch("sites").fetch(site)
  final = current.fetch("sites").fetch(site)
  convert = ->(id) { id.sub(/\Afootlight:/, BilingualAcceptance::Graph::PREFIX) }
  published_ids = frozen.roots.map { |row| row["@id"] }
  snapshot_ids = initial["publishable_identities"].map(&convert)
  reconciliation = frozen.roots.map do |root|
    id = root["@id"]
    pages = initial["event_pages"].select { |page| convert.call(page["rdf_uri"]) == id }
    url_matches = initial["event_pages"].select { |page| frozen.urls(root).include?(page["url"]) }
    { "identity" => id, "classification" => snapshot_ids.include?(id) ? "publishable_in_both" : pages.any? ? "stored_not_publishable" : "identity_absent_from_snapshot",
      "stored_pages" => pages, "same_url_other_identity" => url_matches,
      "timing_cause" => snapshot_ids.include?(id) ? nil : "not_proven_export_timestamp_unknown" }
  end
  File.write(File.join(output, "#{site}-identity-reconciliation.json"), JSON.pretty_generate(reconciliation))
  [site, { "accounted_frozen_roots" => reconciliation.size, "population" => reconciliation.map { |r| r["classification"] }.tally,
    "snapshot_only" => snapshot_ids - published_ids, "snapshot_publishable" => snapshot_ids.size,
    "generation" => final["generation"], "rdf" => deltas.transform_values { |d| d.except("missing", "extra") } }]
end
{ "pda" => "qa-report.json", "cogeco" => "cogeco-report.json", "cogeco_discovery" => "cogeco-discovery-report.json",
  "historical_import" => "import-trial.json", "language_graphs" => "lifecycle.json", "protected_databases" => "protected-databases.json" }.each do |key, filename|
  report[key] = read.call(File.join(output, filename)) if File.exist?(File.join(output, filename))
end
if report["language_graphs"]
  report["language_graphs"].fetch("sites").each do |site, modes|
    baseline = BilingualAcceptance::Graph.new(nodes: read.call(File.join(previous, "original/#{site}-generated.json")), site: site)
    modes.each do |mode, row|
      generated = BilingualAcceptance::Graph.new(nodes: read.call(File.join(output, "#{site}-#{mode}.json")), site: site)
      delta = baseline.compare(generated)
      row["original_rdf_preserved"] = delta["status"]
      File.write(File.join(output, "#{site}-#{mode}-rdf-differences.json"), JSON.pretty_generate(delta))
    end
  end
end
report["historical_cohort"] = { "original_observation" => { "confirmed_past" => 705, "review_holds" => 17 },
  "original_evidence_file" => "previous/import-trial.json", "final_observation" => report["historical_import"]&.slice("exclusions", "held_candidates"),
  "interpretation" => "Historical evidence is retained; changed classifications require explanation, never forced target counts" }
report["status"] = "FAIL" if report["sites"].values.any? { |site| site.dig("rdf", "frozen_vs_final", "status") == "FAIL" }
report["limits"] = ["Frozen-published versus snapshot differences remain failures even when unchanged by migration",
  "QA cohort graph comparison preserves stored output; queued full Event refresh jobs are not executed",
  "No independent resolved Location fingerprint has been established; venue names are not substituted for Artsdata URIs",
  "Whole-site completeness is outside the operator's bounded pairing acceptance scope"]
File.write(File.join(output, "report.json"), JSON.pretty_generate(report) + "\n")
puts JSON.generate({ status: report["status"], roots: report["sites"].transform_values { |s| s["accounted_frozen_roots"] },
  pda_lifecycle: report.dig("pda", "lifecycle", "status"), cogeco_discovery: report.dig("cogeco_discovery", "status") })
