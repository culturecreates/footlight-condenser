# frozen_string_literal: true

require "test_helper"
require "open3"

class RestoreAcceptanceSnapshotsTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("script/restore_acceptance_snapshots.sh").to_s

  def run_script(*args)
    # Never provide archive files or a confirmation that could create a DB.
    Open3.capture3({ "PGHOST" => "/var/run/postgresql", "PGHOSTADDR" => nil,
      "DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil, "RAILS_ENV" => "development" },
      "bash", SCRIPT, *args)
  end

  test "help documents explicit local-only restore preflight" do
    output, error, status = run_script("--help")
    assert status.success?, error
    assert_includes output, "--status"
    assert_includes output, '--confirm "RESTORE QA TOKEN"'
    assert_includes output, "footlight_condenser_acceptance_TOKEN"
  end

  test "missing tag or archive paths fails without contacting PostgreSQL" do
    _out, error, status = run_script("--status")
    refute status.success?
    assert_includes error, "Usage:"
  end

  test "invalid tag is rejected before any database activity" do
    _out, error, status = run_script("--condenser", "/no-file", "--wringer", "/no-file",
      "--tag", "../production", "--status")
    refute status.success?
    assert_includes error, "Usage:"
  end

  test "confirmation requires exact tag phrase" do
    _out, error, status = run_script("--condenser", "/no-file", "--wringer", "/no-file",
      "--tag", "pda_qa", "--confirm", "RESTORE QA other")
    refute status.success?
    assert_includes error, "Require --status or --confirm"
  end
end
