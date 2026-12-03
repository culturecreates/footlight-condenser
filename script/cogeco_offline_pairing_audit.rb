# frozen_string_literal: true

# Operator-provided HTML only. Read-only QA diagnostic: no HTTP/DB requests,
# Source updates, Webpages, RDF minting, or exports.
require "json"
require "optparse"
require_relative "../config/environment"

captures = {}
out = nil
OptionParser.new do |opts|
  opts.on("--html LANG:PAGE:PATH") do |value|
    lang, page_raw, file = value.split(":", 3)
    abort "Invalid capture #{value.inspect}" unless %w[en fr].include?(lang) &&
      page_raw.to_s.match?(/\A[1-4]\z/) && file && File.file?(file)
    key = [lang, page_raw.to_i]
    abort "Duplicate capture #{key.inspect}" if captures.key?(key)
    captures[key] = file
  end
  opts.on("--json PATH") { |path| out = path }
end.parse!(ARGV)
abort "Unexpected arguments" unless ARGV.empty?
abort "Refusing production" if Rails.env.production?
abort "Refusing overwrite #{out}" if out && File.exist?(out)
abort "At least one --html required" if captures.empty?

pages = captures.sort.to_h do |(lang, number), path|
  capture = ResourceLists::CogecoSnapshotValidation.call(
    language: lang, page: number, html: File.binread(path))
  puts "#{lang} page=#{number} #{capture[:status]} cards=#{capture[:cards].size} problems=#{capture[:problems].inspect}"
  [[lang, number], capture.merge(source_path: path)]
end
full = %w[en fr].product((1..4).to_a)
missing = full - pages.keys
observed = full.all? { |key| pages[key] && pages[key][:status] == "observed" }
streams = %w[en fr].to_h do |lang|
  [lang, pages.filter_map { |(l, _), page| page[:cards] if l == lang && page[:status] == "observed" }.flatten]
end
alignment = ResourceLists::KeyedCalendarAlignment.call(streams: streams)
collisions = ResourceLists::KeyedCalendarCollisionEvidence.call(pages: pages)
unsafe_keys = collisions.fetch(:unsafe_keys)
noncolliding_pairs = alignment.pairs.select { |pair| pair.urls.values.none?(&:nil?) && !unsafe_keys.include?(pair.key) }
status = if !observed
  "unverified_incomplete_capture"
elsif alignment.status == "invalid"
  "invalid_keyed_mapping"
elsif alignment.status == "incomplete"
  "verified_capture_with_unmatched_keys"
else
  "complete_keyed_alignment_in_captures"
end
# Even a complete capture set is historical snapshot evidence, never an
# authoritative discovery result, until separately validated in the live flow.
report = { read_only: true, status: status, input_mode: "operator_saved_html",
  inventory_authoritative: false, expected_pages_per_language: 4,
  missing_captures: missing.map { |lang, number| { language: lang, page: number } },
  pages: pages.map { |(lang, number), item| item.merge(language: lang, page: number) },
  collision_evidence: collisions,
  alignment: { status: alignment.status, digest: alignment.digest,
    noncolliding_candidates: noncolliding_pairs.map { |pair| { key: pair.key, urls: pair.urls } },
    accepted_pairs: [], accepted_pair_count: 0,
    errors: alignment.errors, paired: alignment.pairs.select { |pair| pair.urls.values.none?(&:nil?) }
      .map { |pair| { key: pair.key, urls: pair.urls } },
    unmatched: alignment.unmatched.map { |pair| { key: pair.key, urls: pair.urls } } },
  rdf_minted: 0, imported: 0,
  note: "Image keys are candidates; inspect collision and translation evidence before treating paired URLs as identical events." }
puts "Capture gate: #{status}; observed pages=#{pages.values.count { |row| row[:status] == 'observed' }}/8; missing=#{missing.size}"
puts "Candidate key groups: #{report[:alignment][:paired].size}; noncolliding=#{noncolliding_pairs.size}; accepted=0; unmatched=#{report[:alignment][:unmatched].size}; alignment=#{alignment.status}"
collisions[:key_collisions].each do |collision|
  puts "  KEY COLLISION #{collision[:language]} #{collision[:key]}"
  collision[:entries].each { |entry| puts "    page=#{entry[:page]} #{entry[:url]}" }
end
if out
  File.write(out, JSON.pretty_generate(report) + "\n")
  puts "Saved #{out}"
end
