#!/usr/bin/env ruby
# frozen_string_literal: true

# Read-only first-pass QA of a local Wringer staging/acceptance cache.
# Does not load Rails, change database records, fetch URLs or disclose HTML.
require "etc"
require "json"
require "optparse"
require "pg"

settings = { port: ENV.fetch("CONDENSER_PGPORT", "5433") }
OptionParser.new do |opts|
  opts.banner = "Usage: bundle exec ruby script/inspect_wringer_snapshot.rb --db NAME [--pgport PORT]"
  opts.on("--db NAME", "Existing local Wringer staging snapshot/work or acceptance DB") { |value| settings[:db] = value }
  opts.on("--pgport PORT", "Local PostgreSQL port (default 5433)") { |value| settings[:port] = value }
  opts.on("-h", "--help", "Print usage") { puts opts; exit 0 }
end.parse!
abort "Unexpected arguments" unless ARGV.empty?
db = settings[:db].to_s
abort "Not an explicitly permitted local Wringer snapshot DB" unless db.match?(
  /\Afootlight_wringer_(?:staging_(?:snapshot|work)|acceptance_[a-z0-9_]{1,18})\z/
)
port_text = settings[:port].to_s
abort "Invalid local PostgreSQL port" unless port_text.match?(/\A[0-9]{1,5}\z/) && port_text.to_i.between?(1, 65_535)
abort "Refusing remote PG configuration or DATABASE_URL override" unless
  (ENV["PGHOST"].to_s.empty? || ENV["PGHOST"] == "/var/run/postgresql") &&
  %w[PGHOSTADDR PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS DATABASE_URL TEST_DATABASE_URL].all? { |key| ENV[key].to_s.empty? } &&
  (ENV["PGUSER"].to_s.empty? || ENV["PGUSER"] == Etc.getpwuid.name)

conn = nil
begin
  conn = PG.connect(host: "/var/run/postgresql", port: port_text.to_i, dbname: db, user: Etc.getpwuid.name)
  conn.exec("SET default_transaction_read_only = on")
  abort "Read-only connection not confirmed" unless conn.exec("SHOW transaction_read_only").getvalue(0, 0) == "on"
  abort "Connected to unexpected database" unless conn.exec("SELECT current_database()").getvalue(0, 0) == db
  columns = conn.exec("SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name='websites'").map { |row| row["column_name"] }
  abort "Missing Wringer cache fields" unless %w[uri html http_response_code scrape_date successful_refresh].all? { |name| columns.include?(name) }

  # status is the latest fetch attempt, while HTML can be retained from an earlier
  # successful fetch. Do not consider every non-200 entry an unusable body.
  sql = <<~SQL
    SELECT
      COUNT(*) AS records,
      COUNT(*) FILTER (WHERE NULLIF(html, '') IS NOT NULL) AS with_html,
      COUNT(*) FILTER (WHERE NULLIF(html, '') IS NULL) AS without_html,
      COUNT(*) FILTER (WHERE http_response_code = 200) AS last_http_200,
      COUNT(*) FILTER (WHERE http_response_code NOT BETWEEN 200 AND 299 OR http_response_code IS NULL) AS last_non_2xx,
      COUNT(*) FILTER (WHERE (http_response_code NOT BETWEEN 200 AND 299 OR http_response_code IS NULL)
        AND NULLIF(html, '') IS NOT NULL) AS last_non_2xx_with_html,
      COUNT(*) FILTER (WHERE (http_response_code NOT BETWEEN 200 AND 299 OR http_response_code IS NULL)
        AND NULLIF(html, '') IS NULL) AS last_non_2xx_without_html,
      COUNT(*) FILTER (WHERE (http_response_code NOT BETWEEN 200 AND 299 OR http_response_code IS NULL)
        AND NULLIF(html, '') IS NOT NULL AND successful_refresh IS NOT NULL
        AND lower(successful_refresh::text) NOT IN ('false', 'f', '0', '')) AS last_failed_with_success_marker,
      MIN(octet_length(NULLIF(html, ''))) AS min_bytes,
      MAX(octet_length(NULLIF(html, ''))) AS max_bytes,
      ROUND(AVG(octet_length(NULLIF(html, '')))) AS avg_bytes,
      ROUND((percentile_cont(0.5) WITHIN GROUP (ORDER BY octet_length(NULLIF(html, ''))))::numeric) AS median_bytes,
      MAX(scrape_date) AS latest_scrape_date
    FROM websites WHERE uri ILIKE $1
  SQL

  status_sql = <<~SQL
    SELECT COALESCE(http_response_code::text, 'NULL') AS http_code,
      COUNT(*) AS records,
      COUNT(*) FILTER (WHERE NULLIF(html, '') IS NOT NULL) AS with_html
    FROM websites WHERE uri ILIKE $1
    GROUP BY http_response_code ORDER BY records DESC, http_code
  SQL

  data = { database: db, port: port_text.to_i, mode: "read_only_historical_cache", sites: {} }
  { "Place des Arts" => "%placedesarts%", "Cogeco" => "%cogeco%" }.each do |name, pattern|
    aggregate = conn.exec_params(sql, [pattern]).first
    median = aggregate.fetch("median_bytes")&.to_i
    small = if median && median.positive?
      conn.exec_params("SELECT COUNT(*) AS n FROM websites WHERE uri ILIKE $1 AND NULLIF(html,'') IS NOT NULL AND octet_length(html) < $2::numeric", [pattern, median * 0.4]).first.fetch("n").to_i
    else
      0
    end
    status_counts = conn.exec_params(status_sql, [pattern]).map { |row|
      { http_code: row.fetch("http_code"), records: row.fetch("records").to_i, with_html: row.fetch("with_html").to_i }
    }
    data[:sites][name] = aggregate.transform_values { |value| value&.match?(/\A\d+\z/) ? value.to_i : value }
      .merge("below_40_percent_of_median" => small, "latest_http_statuses" => status_counts)
  end
  data[:limitations] = [
    "Byte size is triage only, not proof of valid Event HTML",
    "A last fetch error may coexist with earlier retained HTML",
    "Stored pages cannot prove current live bilingual parity",
    "This audit has not matched Condenser's publishable Event identities"
  ]
  puts JSON.pretty_generate(data)
ensure
  conn&.close unless conn&.finished?
end
