# frozen_string_literal: true

# Run with the existing explicitly selected local QA database:
# EVENT_LIFECYCLE_WEBSITE_ID=588 EVENT_LIFECYCLE_OUTPUT=tmp/pda-saved-audit \
#   bin/condenser --db YOUR_LOCAL_QA_DB runner script/audit_saved_event_lifecycle.rb
# Optional EVENT_LIFECYCLE_CANDIDATE_IDS points to a JSON array of exact QA IDs.
# This entry point is deliberately dry-run only and requires a QA Website copy.
require "csv"
require "json"
require "fileutils"
require "open3"

id = Integer(ENV.fetch("EVENT_LIFECYCLE_WEBSITE_ID"), 10)
raise "Expected a positive QA Website ID" unless id.positive?
output = File.expand_path(ENV.fetch("EVENT_LIFECYCLE_OUTPUT"), Rails.root)
raise "Output directory already exists; preserve prior evidence" if File.exist?(output)
FileUtils.mkdir_p(output, mode: 0o700)
File.chmod(0o700, output)
ids = JSON.parse(File.read(ENV["EVENT_LIFECYCLE_CANDIDATE_IDS"])) if ENV["EVENT_LIFECYCLE_CANDIDATE_IDS"].present?
frozen_reference = ENV["EVENT_LIFECYCLE_AS_OF"].present?
# An ordinary audit may acquire fresh saved HTML via Wringer after it starts.
# An explicit AS_OF is a frozen evidence cutoff, never silently advanced.
as_of = frozen_reference ? Time.iso8601(ENV.fetch("EVENT_LIFECYCLE_AS_OF")) : Time.current
raise "Reference time is in the future" if as_of > Time.current + 1.second

rows_file = File.open(File.join(output, "private-decisions.jsonl"), File::WRONLY | File::CREAT | File::EXCL, 0o600)
csv_file = File.open(File.join(output, "private-decisions.csv"), File::WRONLY | File::CREAT | File::EXCL, 0o600)
csv = CSV.new(csv_file)
csv << %w[mode applied event_id url language rdf_uri archive_date saved_extracted_dates classification reason provider cache_id lookup_key_kind observation_time http_status fingerprint inventory_scope]
begin
  raise "Audit must begin outside an existing transaction" if ActiveRecord::Base.connection.transaction_open?
  report = ActiveRecord::Base.transaction(isolation: :repeatable_read) do
    ActiveRecord::Base.connection.execute("SET TRANSACTION READ ONLY")
    raise "Read-only transaction was not established" unless ActiveRecord::Base.connection.select_value("SHOW transaction_read_only") == "on"
    website = Website.find(id)
    raise "Use an isolated QA Website copy" unless website.test_copy_of_website_id.present?
    EventLifecycle::SavedEvidenceAudit.call(website: website, as_of: as_of, webpage_ids: ids,
      allow_new_observations: !frozen_reference) do |row|
      rows_file.puts(JSON.generate(row))
      fetch = row.fetch(:evidence).with_indifferent_access[:fetch] || {}
      csv << [row[:mode], row[:applied], row[:webpage_id], row[:url], row[:language], row[:rdf_uri], row[:archive_date],
        JSON.generate(row[:dates]), row[:classification], row[:reason], fetch[:provider], fetch[:provider_record_id],
        fetch[:lookup_key_kind], fetch[:source_fetched_at], fetch[:http_status], fetch[:fingerprint], row[:inventory_scope]]
      rows_file.flush
      csv_file.flush
    end
  end
  sha, status = Open3.capture2("git", "rev-parse", "HEAD", chdir: Rails.root.to_s)
  report[:source_sha] = status.success? ? sha.strip : nil
  state, state_status = Open3.capture2("git", "status", "--porcelain", "--untracked-files=normal", chdir: Rails.root.to_s)
  report[:source_dirty] = state_status.success? ? state.present? : nil
  report[:runtime] = { ruby: RUBY_DESCRIPTION, rails: Rails.version, timezone: Time.zone.name,
    postgresql: ActiveRecord::Base.connection.database_version.to_s }
  report[:status] = report[:classifications]["unavailable"].positive? || report[:classifications]["held"].positive? ? "INCONCLUSIVE" : "PASS_DRY_RUN_ONLY"
  report[:condenser_transaction] = "read_only_repeatable_read"
  report[:decision_rows_sha256] = Digest::SHA256.file(rows_file.path).hexdigest
  File.write(File.join(output, "summary.json"), JSON.pretty_generate(report) + "\n", mode: "wx", perm: 0o600)
  puts JSON.generate(report)
rescue Exception => error
  File.write(File.join(output, "interrupted.json"), JSON.generate(status: "INCOMPLETE", error_class: error.class.name) + "\n", mode: "wx", perm: 0o600)
  raise
ensure
  rows_file.close
  csv_file.close
end
