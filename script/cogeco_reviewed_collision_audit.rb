# frozen_string_literal: true

# Offline fixture verification of explicitly reviewed ambiguous image keys.
# This never changes the production extractor, Sources, cache, DB, Webpages,
# RDF URIs, or Artsdata exports. The review JSON is human-supplied evidence.
require "json"
require "optparse"
require_relative "../config/environment"

captures = nil
review_file = nil
out = nil
OptionParser.new do |opts|
  opts.on("--captures PATH") { |value| captures = value }
  opts.on("--review PATH") { |value| review_file = value }
  opts.on("--json PATH") { |value| out = value }
end.parse!(ARGV)
abort "Unexpected arguments" unless ARGV.empty?
abort "Refusing production" if Rails.env.production?
abort "Provide existing --captures and --review JSON files" unless [captures, review_file].all? { |path| path && File.file?(path) }
abort "Refusing overwrite #{out}" if out && File.exist?(out)

capture = JSON.parse(File.read(captures))
abort "Expected a read-only Cogeco report" unless capture["read_only"] == true &&
  capture["status"] == "invalid_keyed_mapping" && capture["inventory_authoritative"] == false
pages = capture.fetch("pages").to_h do |page|
  [[page.fetch("language"), page.fetch("page")], {
    status: page.fetch("status"),
    cards: page.fetch("cards").map { |card| { key: card.fetch("key"), url: card.fetch("url") } }
  }]
end
all_pages = %w[en fr].product((1..4).to_a)
abort "Incomplete or unverified captures" unless all_pages.sort == pages.keys.sort &&
  pages.values.all? { |page| page.fetch(:status) == "observed" }

collisions = ResourceLists::KeyedCalendarCollisionEvidence.call(pages: pages)
review = JSON.parse(File.read(review_file))
result = ResourceLists::ReviewedKeyCollisionResolution.call(pages: pages, collision_evidence: collisions, review: review)
alignment = result[:streams] && ResourceLists::KeyedCalendarAlignment.call(streams: result[:streams])
status = if result[:status] != "reviewed_fixture"
  "invalid_review"
elsif !alignment.complete?
  "invalid_reviewed_alignment"
else
  "reviewed_fixture_aligned"
end
report = { read_only: true, status: status, inventory_authoritative: false, imported: 0, rdf_minted: 0,
  review: result.except(:streams), alignment: alignment && {
    status: alignment.status, errors: alignment.errors, digest: alignment.digest,
    paired_count: alignment.pairs.length, unmatched_count: alignment.unmatched.length,
    pairs: alignment.complete? ? alignment.pairs.map { |pair| { key: pair.key, urls: pair.urls } } : []
  }, note: "Human-reviewed fixture result only; does NOT validate automatic extraction or authorize discovery import." }
puts "Review: #{result[:status]}; errors=#{result[:errors].inspect}"
puts "Alignment: #{alignment&.status || 'not_attempted'}; candidate_pairs=#{alignment&.pairs&.length || 0}; accepted_imports=0"
if out
  File.write(out, JSON.pretty_generate(report) + "\n")
  puts "Saved #{out}"
end
