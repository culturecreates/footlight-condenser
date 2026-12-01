#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "json"
require "optparse"
require "fileutils"
require_relative "network_guard"
require_relative "generation"
options = {}
OptionParser.new do |parser|
  parser.on("--app-root DIRECTORY") { |value| options[:root] = value }
  parser.on("--output DIRECTORY") { |value| options[:output] = value }
  parser.on("--phase NAME") { |value| options[:phase] = value }
end.parse!
raise "Expected a protected acceptance DB" unless ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV", "").match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_(?:original|work)\z/)
raise "Development acceptance environment required" unless ENV["RAILS_ENV"] == "development"
File.umask(0o077)
BilingualAcceptance::NetworkGuard.install!
Dir.chdir(options.fetch(:root))
require File.join(options.fetch(:root), "config/environment")
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
connection = ActiveRecord::Base.connection
connection.execute("SET default_transaction_read_only=on")
raise "Unexpected connected DB" unless connection.select_value("SELECT current_database()") == ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV")
FileUtils.mkdir_p(options.fetch(:output), mode: 0o700)
result = { "phase" => options.fetch(:phase), "sites" => {} }
%w[placedesarts-com amphitheatrecogeco-com].each do |seedurl|
  site = Website.find_by!(seedurl: seedurl)
  selected = EventsController.new.publishable_events(seedurl).map(&:to_s).sort
  pages = site.webpages.includes(:rdfs_class).map { |page| page.attributes.slice("id", "url", "language", "rdf_uri", "archive_date").merge("class" => page.rdfs_class.name) }
  event_class = RdfsClass.find_by!(name: "Event")
  sources = site.sources.includes(:property).map do |source|
    { "id" => source.id, "language" => source.language, "selected" => source.selected?, "property" => source.property.label,
      "class" => source.property.rdfs_class.name, "algorithm_sha256" => Digest::SHA256.hexdigest(source.algorithm_value.to_s) }
  end
  data = { "website_id" => site.id, "default_language" => site.default_language, "publishable_identities" => selected,
    "event_pages" => pages.select { |page| page["class"] == "Event" }, "resource_lists" => pages.select { |page| page["class"] == "ResourceList" }, "sources" => sources }
  generation = BilingualAcceptance::Generation.call(selected)
  graph, failures = generation.values_at(:nodes, :failures)
  File.write(File.join(options.fetch(:output), "#{seedurl}-generated.json"), JSON.generate(graph))
  data["generation"] = { "status" => failures.empty? ? "PASS" : "FAIL", "failures" => failures, "partial_component_union" => failures.any? }
  result["sites"][seedurl] = data
end
result["network_attempts"] = BilingualAcceptance::NetworkGuard.attempts
cache_rows = Distillator::FetchCache.where("normalized_url ILIKE '%placedesarts%' OR normalized_url ILIKE '%cogeco%'")
  .pluck(:id, :uri_key, :normalized_url, :html, :http_response_code, :scrape_date, :successful_refresh)
cache_input = cache_rows.map do |id, key, url, html, status, date, success|
  { "uri" => key, "html" => html, "http_response_code" => status.to_s, "scrape_date" => date&.iso8601,
    "successful_refresh" => success&.iso8601, "cache_origin" => "condenser_snapshot", "record_id" => id, "normalized_url" => url }
end
File.write(File.join(options.fetch(:output), "private-condenser-cache.json"), JSON.generate(cache_input))
result["condenser_fetch_cache"] = cache_input.group_by { |row| row["normalized_url"].include?("placedesarts") ? "placedesarts-com" : "amphitheatrecogeco-com" }.transform_values do |rows|
  english = rows.select { |row| row["html"].to_s.match?(/<html[^>]*lang=["']en/i) }
  { "rows" => rows.size, "english_html" => english.size,
    "english_hosts" => english.map { |row| URI.parse(row["normalized_url"]).host }.tally,
    "english_event_documents" => english.count { |row| URI.parse(row["normalized_url"]).path.match?(%r{/en/(?:event|evenement|spectacles|shows)/}) } }
end
File.write(File.join(options.fetch(:output), "snapshot.json"), JSON.pretty_generate(result) + "\n")
puts JSON.generate(result["sites"].transform_values { |value| { "publishable" => value["publishable_identities"].size, "generation" => value["generation"]["status"] } })
