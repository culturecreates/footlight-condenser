# frozen_string_literal: true

# Replay previously validated page captures through generic group review.
# Strictly read-only. No live fetch, migrations, imports, RDF minting, or
# source/website configuration changes.
require "json"
require "optparse"
require_relative "../config/environment"

captures_file = nil
output = nil
OptionParser.new do |opts|
  opts.on("--captures PATH") { |path| captures_file = path }
  opts.on("--json PATH") { |path| output = path }
end.parse!(ARGV)
abort "Unexpected arguments" unless ARGV.empty?
abort "Refusing production" if Rails.env.production?
abort "Provide existing --captures JSON file" unless captures_file && File.file?(captures_file)
abort "Refusing overwrite #{output}" if output && File.exist?(output)

source = JSON.parse(File.read(captures_file))
abort "Expected original read-only non-authoritative Cogeco snapshot audit" unless source["read_only"] == true &&
  source["inventory_authoritative"] == false && source["expected_pages_per_language"] == 4 &&
  source["input_mode"] == "operator_saved_html"
pages = {}
source.fetch("pages").each do |item|
  key = [item.fetch("language"), item.fetch("page")]
  abort "Duplicate page in report: #{key.inspect}" if pages.key?(key)
  pages[key] = { status: item.fetch("status"), problems: item.fetch("problems"),
    cards: item.fetch("cards").map { |card| { key: card.fetch("key"), url: card.fetch("url") } } }
end
expected = %w[en fr].product((1..4).to_a)
result = ResourceLists::KeyedPairingValidation.call(pages: pages, expected_pages: expected)
counts = result.fetch(:groups).group_by(&:status).transform_values(&:size)
report = { read_only: true, inventory_authoritative: false, import_authorized: false, rdf_minted: 0,
  status: result[:status], missing_pages: result[:missing_pages], extra_pages: result[:extra_pages],
  unverified_pages: result[:unverified_pages], candidate_count: result[:candidate_count],
  group_counts: counts, groups: result[:groups].map { |group| { key: group.key, status: group.status, urls: group.urls } },
  unkeyed: result[:unkeyed], errors: result[:errors],
  verified_pair_count: result[:verified_pair_count], conflict_count: result[:conflict_count],
  note: "Historical saved-capture candidates only. No event-page HTML supplied, no translation verification, no import." }
puts "Inventory=#{report[:status]} groups=#{counts.inspect} candidates=#{report[:candidate_count]} verified=0 imports=0"
report[:groups].select { |group| group[:status] != "candidate_pair" }.each do |group|
  puts "  #{group[:status]} key=#{group[:key]} en=#{group[:urls]['en'].inspect} fr=#{group[:urls]['fr'].inspect}"
end
if output
  File.write(output, JSON.pretty_generate(report) + "\n")
  puts "Saved #{output}"
end
