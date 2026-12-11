# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

class SavedEventLifecycleCliTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  self.use_transactional_tests = false

  setup do
    @parent = Website.find_by(seedurl: "placedesarts-com")
    @created_parent = @parent.nil?
    @parent ||= Website.create!(name: "CLI policy parent", seedurl: "placedesarts-com")
    @copy = Website.create!(name: "CLI isolated QA", seedurl: "cli-qa-#{SecureRandom.hex(6)}", test_copy_of_website: @parent)
    @property = Property.create!(label: "Dates", uri: "urn:cli:dates:#{SecureRandom.hex(6)}",
      rdfs_class: RdfsClass.find_or_create_by!(name: "Event"), value_datatype: "xsd:dateTime")
    source = @copy.sources.create!(property: @property, selected: true, language: "", algorithm_value: "xpath=//time/@datetime")
    @page = @copy.webpages.create!(url: "https://example.org/cli/#{SecureRandom.hex(6)}", language: "en",
      rdfs_class: @property.rdfs_class, rdf_uri: "urn:cli:#{SecureRandom.hex(6)}")
    html = '<html><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    key = Distillator::QaFetchIsolation.cache_key(uri_key: Distillator::WringerUrlKey.call(@page.url).uri_key, website_id: @copy.id)
    @cache = Distillator::FetchCache.create!(uri_key: key, body: html, html: html, http_response_code: 200,
      successful_refresh: 1.day.ago, scrape_date: 1.day.ago, final_url: @page.url)
    @directory = Dir.mktmpdir("lifecycle-cli-")
    actual = ActiveRecord::Base.connection.raw_connection
    raise "Only guarded tests may create subprocess fixtures" unless actual.db == ENV.fetch("CONDENSER_LOCAL_TEST_DB") && actual.db.end_with?("_test")
    @environment = { "RAILS_ENV" => "test", "PGHOST" => actual.host, "PGPORT" => actual.port.to_s, "PGUSER" => actual.user,
      "CONDENSER_LOCAL_TEST_DB" => actual.db, "EVENT_LIFECYCLE_WEBSITE_ID" => @copy.id.to_s,
      "EVENT_LIFECYCLE_OUTPUT" => File.join(@directory, "result"), "CONDENSER_WRINGER_EVIDENCE_ENABLED" => "false" }
  end

  teardown do
    @cache&.destroy!
    @copy&.destroy!
    @property&.destroy!
    @parent&.destroy! if @created_parent
    FileUtils.remove_entry(@directory) if @directory && File.directory?(@directory)
  end

  def run_cli(preload: nil)
    command = [RbConfig.ruby, "-r", Rails.root.join("config/environment").to_s]
    command += ["-r", preload] if preload
    Open3.capture3(@environment, *command, Rails.root.join("script/audit_saved_event_lifecycle.rb").to_s, chdir: Rails.root.to_s)
  end

  test "the actual CLI streams private results and leaves the database unchanged" do
    before = [@copy.reload.attributes, @page.reload.attributes, Statement.order(:id).map(&:attributes), @cache.reload.attributes]
    stdout, stderr, status = run_cli
    assert status.success?, stderr
    report = JSON.parse(stdout.lines.last)
    assert_equal "PASS_DRY_RUN_ONLY", report["status"]
    assert_equal "read_only_repeatable_read", report["condenser_transaction"]
    assert_equal({ "excluded" => 1, "retained" => 0, "held" => 0, "unavailable" => 0 }, report["classifications"])
    assert_equal 64, report["implementation_digest"].size
    file = File.join(@environment["EVENT_LIFECYCLE_OUTPUT"], "private-decisions.jsonl")
    row = JSON.parse(File.read(file))
    assert_equal @page.rdf_uri, row["rdf_uri"]
    assert_equal false, row["applied"]
    assert_equal "qa_private", row.dig("evidence", "fetch", "namespace")
    assert_equal Digest::SHA256.file(file).hexdigest, report["decision_rows_sha256"]
    assert_equal 0o600, File.stat(file).mode & 0o777
    assert_equal 2, CSV.read(File.join(@environment["EVENT_LIFECYCLE_OUTPUT"], "private-decisions.csv")).size
    assert_equal before, [@copy.reload.attributes, @page.reload.attributes, Statement.order(:id).map(&:attributes), @cache.reload.attributes]
    assert_equal 0, @copy.event_lifecycle_runs.count
  end

  test "an attempted database write in the CLI fails read-only and records incomplete evidence" do
    fault = File.join(@directory, "write-fault.rb")
    File.write(fault, <<~RUBY)
      module EventLifecycle
        class SavedEvidenceAudit
          def self.call(**)
            ActiveRecord::Base.connection.execute("UPDATE public.websites SET name = name WHERE false")
          end
        end
      end
    RUBY
    _stdout, stderr, status = run_cli(preload: fault)
    refute status.success?
    assert_match(/ReadOnlySqlTransaction/, stderr)
    output = @environment["EVENT_LIFECYCLE_OUTPUT"]
    assert_equal "INCOMPLETE", JSON.parse(File.read(File.join(output, "interrupted.json")))["status"]
    refute File.exist?(File.join(output, "summary.json"))
  end
end
