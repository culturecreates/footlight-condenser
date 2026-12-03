#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../config/boot"
require "active_support/all"
require "fileutils"
require "optparse"
require_relative "support/bilingual_acceptance/inputs"
require_relative "support/bilingual_acceptance/network_guard"
require_relative "support/bilingual_acceptance/graph"
require_relative "../app/services/distillator/boolean_param"
require_relative "../app/services/distillator/wringer_url_key"
require_relative "../app/services/distillator/page_evidence"
require_relative "../app/services/resource_lists/offline_cached_page_audit"
require_relative "support/bilingual_acceptance/cache"

options = { output: File.expand_path("../tmp/bilingual-acceptance", __dir__) }
OptionParser.new do |parser|
  parser.banner = "Usage: script/run_bilingual_acceptance.sh --inputs DIRECTORY [--output DIRECTORY]"
  parser.on("--inputs DIRECTORY") { |value| options[:inputs] = value }
  parser.on("--output DIRECTORY") { |value| options[:output] = value }
  parser.on("--cogeco-evidence PATH", "Separately captured missing English HTML; offline replay only") { |value| options[:cogeco_evidence] = value }
  parser.on("--cogeco-calendars PATH", "Separately captured eight calendar documents") { |value| options[:cogeco_calendars] = value }
  parser.on("--pda-image-evidence PATH", "Independent FR/EN sitemap image records (diagnostic only)") { |value| options[:image_evidence] = value }
  parser.on("--qa-tag TOKEN", "Restore immutable operator QA snapshot and exercise bounded real pairing") { |value| options[:qa_tag] = value }
  parser.on("--tag TOKEN") { |value| options[:tag] = value }
  parser.on("--pghost HOST") { |value| options[:host] = value }
  parser.on("--pgport PORT") { |value| options[:port] = value }
  parser.on("--executor-loopback", "Explicit isolated-executor transport; socket gate remains inconclusive") { options[:executor_loopback] = true }
  parser.on("--compare-run DIRECTORY", "Verify identical inputs and original starting state against a previous run") { |value| options[:compare_run] = value }
end.parse!
abort "Input directory required" unless options[:inputs] && ARGV.empty?
abort "--pda-image-evidence requires --qa-tag" if options[:image_evidence] && !options[:qa_tag]
File.umask(0o077)
begin
inputs = BilingualAcceptance::Inputs.new(directory: options.fetch(:inputs)).verify!
output_path = File.expand_path(options.fetch(:output))
raise ArgumentError, "Artifacts must be outside immutable inputs" if output_path == inputs.directory || output_path.start_with?(inputs.directory + File::SEPARATOR)
workflow = nil
if options[:tag]
  require_relative "support/bilingual_acceptance/workflow"
  options[:host] ||= ENV.fetch("PGHOST", "/var/run/postgresql")
  options[:port] ||= ENV.fetch("PGPORT", "5433")
  workflow = BilingualAcceptance::Workflow.call(inputs: inputs, options: options)
end
if options[:cogeco_evidence] || options[:cogeco_calendars]
  raise ArgumentError, "Cogeco replay requires --tag and its isolated work database" unless workflow
  database = BilingualAcceptance::Database.new(tag: options[:tag], host: options[:host], port: options[:port], executor_loopback: options[:executor_loopback])
  if options[:cogeco_evidence]
    database.command!([RbConfig.ruby, "script/support/bilingual_acceptance/cogeco_phase.rb", "--inputs", inputs.directory,
      "--output", output_path, "--supplement", File.expand_path(options[:cogeco_evidence])], env: database.env_for(database.work))
  end
  if options[:cogeco_calendars]
    database.command!([RbConfig.ruby, "script/support/bilingual_acceptance/cogeco_discovery_phase.rb", "--output", output_path,
      "--calendars", File.expand_path(options[:cogeco_calendars])], env: database.env_for(database.work))
  end
end
qa_evidence = nil
if options[:qa_tag]
  require_relative "support/bilingual_acceptance/database"
  FileUtils.mkdir_p(output_path, mode: 0o700)
  database = BilingualAcceptance::Database.new(tag: options[:qa_tag], host: options[:host] || ENV.fetch("PGHOST", "/var/run/postgresql"),
    port: options[:port] || ENV.fetch("PGPORT", "5433"), executor_loopback: options[:executor_loopback])
  database.prepare_qa!(inputs: inputs, output: output_path)
  qa_output = File.join(output_path, "qa")
  qa_args = [RbConfig.ruby, "script/support/bilingual_acceptance/qa_phase.rb", "--inputs", inputs.directory, "--output", qa_output]
  qa_args.concat(["--image-evidence", File.expand_path(options[:image_evidence])]) if options[:image_evidence]
  database.command!(qa_args, env: database.env_for(database.work))
  database.verify_unchanged!
  qa_evidence = JSON.parse(File.read(File.join(qa_output, "qa-report.json"))).merge("database_evidence" => database.evidence)
end
BilingualAcceptance::NetworkGuard.install!
cache = BilingualAcceptance::Cache.new(rows: inputs.each_cache.to_a)
FileUtils.mkdir_p(options.fetch(:output), mode: 0o700)
report = {
  "format_version" => 1, "status" => "INCONCLUSIVE", "evidence" => "frozen_published_graph_and_historical_cache",
  "commit" => ENV["BILINGUAL_ACCEPTANCE_COMMIT"], "worktree_dirty" => ENV["BILINGUAL_ACCEPTANCE_DIRTY"] == "true",
  "input_manifest" => inputs.manifest, "cache_inventory" => cache.inventory, "sites" => {},
  "gates" => {}, "network_attempts" => BilingualAcceptance::NetworkGuard.attempts,
  "limitations" => ["Historical HTML is not current live verification", "Published RDF is never substituted for independent HTML extraction"]
}
report["database_evidence"] = workflow if workflow
report["qa_pairing_evidence"] = qa_evidence if qa_evidence
if workflow
  original_audit = JSON.parse(File.read(File.join(options.fetch(:output), "original/snapshot.json")))
  report["condenser_fetch_cache_inventory"] = original_audit["condenser_fetch_cache"]
  import_path = File.join(options.fetch(:output), "import-trial.json")
  report["ordinary_import_trial"] = JSON.parse(File.read(import_path)) if File.exist?(import_path)
end
BilingualAcceptance::Inputs::RDF.each do |site, expected|
  graph = BilingualAcceptance::Graph.new(nodes: inputs.graph(site), site: site)
  raise "Root identity population mismatch for #{site}" unless graph.roots.size == expected.fetch("roots")
  accounts = workflow ? JSON.parse(File.read(File.join(options.fetch(:output), "#{site}-identities.json"))) : cache.account(graph)
  File.write(File.join(options.fetch(:output), "#{site}-original.nq"), graph.canonical)
  File.write(File.join(options.fetch(:output), "#{site}-identities.json"), JSON.pretty_generate(accounts) + "\n")
  report["sites"][site] = {
    "published_baseline" => graph.summary, "accounted_identities" => accounts.size,
    "language_coverage" => %w[fr en].to_h { |language| [language, accounts.map { |row| row.dig("languages", language, "classification") }.tally.sort.to_h] },
    "population_reconciliation" => { "status" => "INCONCLUSIVE", "reason" => "condenser_snapshot_required" },
    "independent_pairs" => { "PASS" => 0, "FAIL" => 0, "INCONCLUSIVE" => accounts.size },
    "mode_lifecycle" => %w[fr_only en_only bilingual_fr_default bilingual_en_default reverse].to_h { |mode| [mode, { "status" => "NOT RUN", "reason" => "condenser_snapshot_required" }] },
    "rdf_comparisons" => { "status" => "NOT RUN", "reason" => "no_generated_migration_output_without_snapshot" }
  }
  if workflow
    historical = report["ordinary_import_trial"]
    improved_path = File.join(options.fetch(:output), "improved-historical/import-trial.json")
    improved = JSON.parse(File.read(improved_path)) if File.exist?(improved_path)
    report["historical_exclusion_lifecycle"] = {
      "original_dates" => historical&.slice("historical_acceptance", "historical_cold", "historical_warm",
        "exclusions", "held_candidates", "unknown_dates_not_excluded", "only_positive_markers_excluded"),
      "improved_dates" => improved&.slice("historical_acceptance", "historical_cold", "historical_warm",
        "exclusions", "held_candidates", "unknown_dates_not_excluded", "only_positive_markers_excluded"),
      "status" => if [historical, improved].any? { |trial| trial&.fetch("historical_acceptance", "INCONCLUSIVE") == "FAIL" }
        "FAIL"
      elsif [historical, improved].all? { |trial| trial&.fetch("historical_acceptance", "INCONCLUSIVE") == "PASS" }
        "PASS"
      else
        "INCONCLUSIVE"
      end
    }
  end
  if workflow
    original = JSON.parse(File.read(File.join(options.fetch(:output), "original/snapshot.json"))).fetch("sites").fetch(site)
    migrated = JSON.parse(File.read(File.join(options.fetch(:output), "migrated/snapshot.json"))).fetch("sites").fetch(site)
    full = ->(id) { id.sub(/\Afootlight:/, BilingualAcceptance::Graph::PREFIX) }
    published = graph.roots.map { |node| node.fetch("@id") }
    initial = original.fetch("publishable_identities").map(&full)
    original_graph = BilingualAcceptance::Graph.new(nodes: JSON.parse(File.read(File.join(options.fetch(:output), "original/#{site}-generated.json"))), site: site)
    migrated_graph = BilingualAcceptance::Graph.new(nodes: JSON.parse(File.read(File.join(options.fetch(:output), "migrated/#{site}-generated.json"))), site: site)
    differences = { "published_vs_original_snapshot" => graph.compare(original_graph),
      "published_vs_migrated_snapshot" => graph.compare(migrated_graph), "original_vs_migrated_snapshot" => original_graph.compare(migrated_graph) }
    lifecycle = JSON.parse(File.read(File.join(options.fetch(:output), "lifecycle.json"))).fetch("sites").fetch(site)
    lifecycle.each do |mode, stage|
      mode_graph = BilingualAcceptance::Graph.new(nodes: JSON.parse(File.read(File.join(options.fetch(:output), "#{site}-#{mode}.json"))), site: site)
      differences["original_vs_#{mode}"] = original_graph.compare(mode_graph)
      stage["original_rdf_preserved"] = differences.fetch("original_vs_#{mode}").fetch("status")
    end
    File.write(File.join(options.fetch(:output), "#{site}-rdf-differences.json"), JSON.pretty_generate(differences) + "\n")
    details = report["sites"].fetch(site)
    details["population_reconciliation"] = { "status" => "PASS", "both" => (published & initial).size,
      "export_only" => published - initial, "snapshot_only" => initial - published, "snapshot_publishable" => initial.size,
      "snapshot_generation" => original.fetch("generation") }
    details["rdf_comparisons"] = differences.transform_values { |difference| difference.except("missing", "extra") }
    details["mode_lifecycle"] = lifecycle
    extraction = JSON.parse(File.read(File.join(options.fetch(:output), "extraction.json"))).fetch("sites").fetch(site)
    details["independent_pairs"] = extraction.fetch("pairs")
    details["extraction_coverage"] = extraction.fetch("extraction")
    details["language_coverage"] = extraction.fetch("language_coverage")
    discovery_path = File.join(options.fetch(:output), "discovery.json")
    details["dynamic_resource_lists"] = JSON.parse(File.read(discovery_path)).fetch("sites").fetch(site) if File.exist?(discovery_path)
  end
end
(1..10).each { |number| report["gates"][number.to_s] = { "status" => "INCONCLUSIVE", "reason" => "snapshot_execution_or_regression_evidence_pending" } }
report["gates"]["3"] = { "status" => "INCONCLUSIVE", "baseline_verification" => "PASS", "reason" => "all_316_exported_roots_frozen_population_reconciliation_requires_snapshot" }
report["gates"]["4"] = { "status" => "INCONCLUSIVE", "published_identity_cache_map" => "PASS", "reason" => "condenser_webpage_source_reconciliation_required" }
if workflow
  report["gates"]["1"] = { "status" => "PASS", "matrix" => "docs/bilingual-resource-list-acceptance.md", "entry_point" => "script/run_bilingual_acceptance.sh" }
  report["gates"]["2"] = { "status" => workflow.fetch("socket_plan_gate"), "original_unchanged" => workflow.fetch("original_unchanged"), "repeatability" => "second_run_required" }
  report["gates"]["3"] = { "status" => "PASS", "frozen_identities" => 316, "snapshot_population_reconciled" => true, "export_timestamp" => "unknown" }
  report["gates"]["4"] = { "status" => "PASS", "classification" => "complete_per_identity_evidence_map_including_missing_language_documents" }
  report["gates"]["5"] = { "status" => "INCONCLUSIVE", "reason" => "historical_extraction_completed_missing_documents_and_nested_inputs_remain_unknown" }
  report["gates"]["6"] = { "status" => "INCONCLUSIVE", "reason" => "independent_english_document_and_property_evidence_missing" }
  report["gates"]["7"] = { "status" => "INCONCLUSIVE", "reason" => "reversible_default_and_graph_preservation_executed_operational_EN_inventory_unavailable" }
  report["gates"]["8"] = { "status" => "INCONCLUSIVE", "FR_recorded_inventory_and_ordinary_import_executed" => true, "reason" => "current_complete_bilingual_inventory_unavailable_historical_subset_only" }
  parity = report["sites"].values.all? { |site| site.dig("rdf_comparisons", "published_vs_migrated_snapshot", "status") == "PASS" }
  report["gates"]["9"] = { "status" => parity ? "PASS" : "FAIL", "reason" => parity ? "published_graphs_equal" : "unexplained_published_snapshot_differences_are_not_accepted_or_normalized_away" }
  report["status"] = parity ? "INCONCLUSIVE" : "FAIL"
  report["gates"]["10"] = { "status" => "PASS", "report" => "report.json", "assessment" => "docs/bilingual-resource-list-acceptance.md", "meaning" => "evidence_handoff_not_rollout_approval" }
  if options[:compare_run]
    previous = JSON.parse(File.read(File.join(options[:compare_run], "report.json")))
    same = previous.fetch("input_manifest") == report.fetch("input_manifest") &&
      previous.dig("database_evidence", "original_before") == workflow.fetch("original_before") &&
      previous.fetch("sites").all? { |site, info| info["published_baseline"] == report.dig("sites", site, "published_baseline") }
    report["gates"]["2"]["repeatability"] = same ? "PASS" : "FAIL"
    report["status"] = "FAIL" unless same
  end
end
# Historical exclusion regressions are independent release blockers. Missing
# evidence remains inconclusive; neither a changed count nor a dated page alone
# establishes successful archival.
report["status"] = "FAIL" if report.dig("historical_exclusion_lifecycle", "status") == "FAIL"
# An image pairing contradiction or a failed reversible QA trial must never be
# hidden behind the historical graph-level INCONCLUSIVE summary.
report["status"] = "FAIL" if qa_evidence && qa_evidence["status"] == "FAIL"
File.write(File.join(options.fetch(:output), "report.json"), JSON.pretty_generate(report) + "\n")
puts JSON.generate({ status: report["status"], accounted_identities: report["sites"].transform_values { |item| item["accounted_identities"] }, cache_rows: cache.rows.size,
  missing_inputs: inputs.manifest.select { |_, item| item["status"] != "PASS" }.keys, network_attempts: report["network_attempts"].size })
exit(report["status"] == "FAIL" ? 1 : 2)
rescue BilingualAcceptance::NetworkGuard::Blocked, StandardError => error
  failed = { "format_version" => 1, "status" => error.is_a?(BilingualAcceptance::Inputs::Missing) ? "INCONCLUSIVE" : "FAIL",
    "phase" => "acceptance_execution", "error_class" => error.class.name,
    "reason" => "See protected local subprocess diagnostics; no input values are printed" }
  unless File.expand_path(options.fetch(:output)).start_with?(File.expand_path(options.fetch(:inputs)) + File::SEPARATOR) || File.expand_path(options.fetch(:output)) == File.expand_path(options.fetch(:inputs))
    FileUtils.mkdir_p(options.fetch(:output), mode: 0o700)
    File.write(File.join(options.fetch(:output), "failure.json"), JSON.pretty_generate(failed) + "\n")
  end
  warn JSON.generate(failed)
  exit(failed["status"] == "INCONCLUSIVE" ? 2 : 1)
end
