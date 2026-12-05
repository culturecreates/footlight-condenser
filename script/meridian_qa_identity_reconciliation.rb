# frozen_string_literal: true

# Offline, read-only reconciliation of QA Webpage IDs with Drupal node pairs.
# Needs a fresh baseline generated after existing_event_webpage_identities was
# added. Does not connect to Rails or PostgreSQL.
require "json"
require "optparse"
require_relative "../app/services/resource_lists/meridian_cache_identity_diagnostics"
require_relative "../app/services/resource_lists/meridian_qa_identity_reconciliation"

cards_path = nil
baseline_path = nil
output = nil
OptionParser.new do |opts|
  opts.on("--cards PATH") { |value| cards_path = value }
  opts.on("--baseline PATH") { |value| baseline_path = value }
  opts.on("--json PATH") { |value| output = value }
end.parse!(ARGV)
abort "Unexpected arguments" unless ARGV.empty?
abort "Missing --cards or --baseline" unless cards_path && baseline_path
abort "Missing input file" unless [cards_path, baseline_path].all? { |path| File.file?(path) }
abort "Refusing overwrite: #{output}" if output && File.exist?(output)

result = ResourceLists::MeridianQaIdentityReconciliation.call(
  cards: JSON.parse(File.read(cards_path)),
  baseline: JSON.parse(File.read(baseline_path))
)
puts "Drupal node groups: #{result[:verified_card_node_groups]}"
puts "QA identity classifications: #{result[:by_kind].inspect}"
result[:decisions].each do |decision|
  puts "  node/#{decision[:node_id]} #{decision[:kind]} EN=#{decision[:urls]['en'].inspect} FR=#{decision[:urls]['fr'].inspect} current_QA_RDF=#{decision[:existing_rdf_uri] || 'none/ambiguous'}"
end
puts "QA RDF URI reused for multiple Drupal nodes: #{result[:rdf_uri_reuse_across_drupal_nodes].size}"
puts "No import, RDF minting, rewriting or archival changes."
if output
  File.write(output, JSON.pretty_generate(result) + "\n")
  puts "Saved #{output}"
end
