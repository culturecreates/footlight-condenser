#!/usr/bin/env ruby
# frozen_string_literal: true

# Read-only audit of publishable Event pages in restored Condenser and Wringer.
# Invoke only under the guarded development environment. No live fetches,
# refresh jobs, migrations, JSON-LD exports or database writes are performed.
require "json"
require "cgi"
require "pg"
require "etc"

tag = ARGV.fetch(0) { abort "Usage: ruby script/audit_acceptance_cache.rb QA_TAG [seedurl...]" }
abort "Invalid QA tag" unless tag.match?(/\A[a-z0-9_]{1,18}\z/)
sites = ARGV.drop(1)
abort "Specify at least one seedurl" if sites.empty? || sites.any? { |site| !site.match?(/\A[a-z0-9_-]+\z/) }
socket = "/var/run/postgresql"
abort "Local socket only" unless (ENV["PGHOST"].nil? || ENV["PGHOST"] == socket) &&
  %w[PGHOSTADDR DATABASE_URL TEST_DATABASE_URL PGSERVICE PGOPTIONS PGDATABASE].all? { |key| ENV[key].to_s.empty? } &&
  ENV["RAILS_ENV"] == "development"
expected_con = "footlight_condenser_acceptance_#{tag}"
expected_wr = "footlight_wringer_acceptance_#{tag}"
port = ENV.fetch("PGPORT", "5433").to_i
abort "Invalid PGPORT" unless port.between?(1, 65_535)

# Only load Rails after verifying that the chosen development DB is the
# separately restored acceptance database. No Rails scheduler is booted.
require_relative "../config/boot"
require_relative "../config/application"
configured = Rails.application.config.database_configuration.fetch("development").fetch("database")
abort "Configured Rails DB is not the acceptance copy" unless configured == expected_con
require_relative "../config/environment"
abort "Restored Condenser is not quarantined" unless ActiveRecord::Base.connection.select_value(
  "SELECT value FROM ar_internal_metadata WHERE key='environment'") == "development"
abort "Scheduled websites present in restored Condenser" unless Website.where.not(schedule_every_days: nil).none? &&
  Website.where.not(schedule_time: nil).none?

begin
  wr = PG.connect(host: socket, port: port, dbname: expected_wr, user: Etc.getpwuid.name)
wr.exec("SET default_transaction_read_only = on")
abort "Not a read-only Wringer session" unless wr.exec("SHOW default_transaction_read_only").getvalue(0, 0) == "on"
abort "Missing Wringer cache table" unless wr.exec("SELECT to_regclass('public.websites')").getvalue(0, 0)
abort "Unexpected Wringer schema" unless %w[uri html http_response_code].all? { |column|
  wr.exec_params("SELECT count(*) FROM information_schema.columns WHERE table_name='websites' AND column_name=$1", [column])
    .getvalue(0, 0) == "1"
}

output = { "mode" => "offline_historical_cache_audit", "sites" => {} }
sites.each do |seedurl|
  website = Website.find_by!(seedurl: seedurl)
  abort "Expected original website, not QA clone" if website.test_copy_of_website_id.present?
  # Use the same publishability criteria as actual export, not an approximation
  # based solely on Dates or archive_date. Freeze original identity selection.
  identities = EventsController.new.publishable_events(seedurl).map(&:to_s).uniq
  pages = website.webpages.event_pages.where(rdf_uri: identities).pluck(:url, :language)
  cached = []
  missing = []
  pages.each do |url, language|
    # Wringer keys may be URL-escaped. Query exact known keys only.
    keys = [url, CGI.escape(url)].uniq
    row = keys.lazy.map { |key|
      wr.exec_params("SELECT html, http_response_code, scrape_date, successful_refresh FROM websites WHERE uri=$1 LIMIT 1", [key]).first
    }.find(&:itself)
    if row
      cached << { url: url, language: language, body: row["html"], http_code: row["http_response_code"],
        scrape_date: row["scrape_date"], successful_refresh: row["successful_refresh"] }
    else
      missing << { url: url, language: language }
    end
  end
  report = ResourceLists::OfflineCachedPageAudit.audit(cached)
  report["missing_cache"] = missing.size
  report["publishable_identities"] = identities.size
  report["event_pages"] = pages.size
  # Do not print private HTML/DSL, full URLs or unredacted data.
  report["warning"] = "This is stored historical HTML, never fresh current-site parity proof"
  output["sites"][seedurl] = report
end
puts JSON.pretty_generate(output)
ensure
  wr&.close unless wr&.finished?
end
