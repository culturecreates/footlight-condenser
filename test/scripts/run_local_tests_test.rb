# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "json"
require "digest"
require "etc"

# Shell contract tests use disposable files and fake commands, never PostgreSQL.
class RunLocalTestsScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  VERSION = "20261125000300"

  def setup
    @root = Dir.mktmpdir("condenser-runner-test-")
    %w[script config db bin commands].each { |name| FileUtils.mkdir_p(File.join(@root, name)) }
    FileUtils.cp(File.join(ROOT, "script/run_local_tests.sh"), File.join(@root, "script/run_local_tests.sh"))
    File.write(File.join(@root, "db/schema.rb"), "ActiveRecord::Schema[8.0].define(version: 2026_11_25_000300) do\nend\n")
    File.write(File.join(@root, "config/database.yml"), "test: {}\n")
    %w[test/focus_test.rb test/other_test.rb test/third_test.rb].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), "")
    end
    @log = File.join(@root, "commands.jsonl")
    @env = { "PATH" => "#{@root}/commands:#{File.dirname(RbConfig.ruby)}:#{ENV.fetch('PATH')}", "TMPDIR" => @root,
      "DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil, "PGHOST" => nil, "PGHOSTADDR" => nil, "PGUSER" => nil, "RAILS_ENV" => nil,
      "CONDENSER_PGPORT" => nil, "CONDENSER_PARTITION_COVERAGE_DIR" => nil, "CONDENSER_PARTITION_PHASE" => nil,
      "FAKE_LOG" => @log, "FAKE_BRANCH" => "fix/runner", "FAKE_READY" => "1", "FAKE_VERSION" => VERSION,
      "FAKE_SHA" => Digest::SHA256.file(File.join(@root, "db/schema.rb")).hexdigest,
      "FAKE_RAILS_SHA" => Digest::SHA1.file(File.join(@root, "db/schema.rb")).hexdigest }
    command("git", 'puts ENV.fetch("FAKE_BRANCH")')
    command("psql", <<~'CODE')
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "psql", args: ARGV, hostaddr: ENV["PGHOSTADDR"]) }
      query = ARGV[ARGV.index("-c") + 1]
      case query
      when /SELECT CASE/ then puts(ENV["FAKE_READY"] == "1" ? "ready" : "missing")
      when /MAX\(version\)/ then puts ENV.fetch("FAKE_VERSION")
      when /key='environment'/ then puts "test"
      when /key='condenser_test_schema_sha'/ then puts ENV.fetch("FAKE_SHA")
      when /key='schema_sha1'/ then puts ENV.fetch("FAKE_RAILS_SHA")
      when /\A(?:DROP|CREATE|INSERT)/ then exit 0
      else abort "Unexpected query #{query}"
      end
    CODE
    command("sudo", 'raise "Unexpected sudo" unless ARGV.shift(2) == ["-u", "postgres"]; exec(*ARGV)')
    logger = <<~'CODE'
      File.open(ENV.fetch("FAKE_LOG"), "a") do |f|
        f.puts JSON.generate(command: File.basename($0), args: ARGV,
          database: ENV["FOOTLIGHT-CONDENSER-DB_TEST"], alias: ENV["FOOTLIGHT_CONDENSER_DB_TEST"],
          rails_env: ENV["RAILS_ENV"], schema: ENV["SCHEMA"], pguser: ENV["PGUSER"], hostaddr: ENV["PGHOSTADDR"],
          phase: ENV["CONDENSER_PARTITION_PHASE"], coverage_dir: ENV["CONDENSER_PARTITION_COVERAGE_DIR"])
      end
      if ARGV[2] == "script/support/test_partition.rb"
        puts ENV.fetch("FAKE_REMAINING", "test/other_test.rb\ntest/third_test.rb")
        exit Integer(ENV.fetch("FAKE_PLAN_EXIT", "0"))
      end
      phase = ENV["CONDENSER_PARTITION_PHASE"]
      exit Integer(ENV.fetch("FAKE_#{phase&.upcase}_EXIT", ENV.fetch("FAKE_EXIT", "0")))
    CODE
    command("bundle", logger)
    executable(File.join(@root, "bin/rails"), logger)
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def run_script(*args, env: {})
    Open3.capture3(@env.merge(env), "bash", File.join(@root, "script/run_local_tests.sh"), *args)
  end

  def calls
    File.exist?(@log) ? File.readlines(@log).map { |line| JSON.parse(line) } : []
  end

  def execution_calls
    calls.reject { |row| row["command"] == "psql" }
  end

  def command(name, body)
    executable(File.join(@root, "commands", name), body)
  end

  def executable(path, body)
    File.write(path, "#!/usr/bin/env ruby\nrequire 'json'\n#{body}\n")
    FileUtils.chmod(0o755, path)
  end

  def test_status_is_read_only_and_distinguishes_not_ready
    stdout, _, status = run_script("--status")
    assert status.success?
    assert_equal "READY\n", stdout
    assert calls.all? { |row| row["args"].last.start_with?("SELECT") }
    assert_empty execution_calls
    stdout, _, status = run_script("--status", env: { "FAKE_READY" => "0" })
    assert_equal 1, status.exitstatus
    assert_match(/NOT READY/, stdout)
  end

  def test_rails_fingerprint_mismatch_refuses_without_implicit_preparation
    _, stderr, status = run_script(env: { "FAKE_RAILS_SHA" => "old-rails-schema" })
    assert_equal 1, status.exitstatus
    assert_match(/Rails schema checksum/, stderr)
    assert_empty execution_calls
    assert calls.all? { |row| row["args"].last.start_with?("SELECT") }
  end

  def test_custom_checksum_or_migration_mismatch_refuses_without_mutation
    [{ "FAKE_SHA" => "old-branch" }, { "FAKE_VERSION" => "20261127000100" }].each do |env|
      _, _, status = run_script(env: env)
      assert_equal 1, status.exitstatus
      assert_empty execution_calls
    end
  end

  def test_valid_run_uses_guarded_rails_runner_and_preserves_arguments
    _, _, status = run_script("--db", "footlight_condenser_explicit_test", "--", "test/services/example_test.rb:42", "-n", "name with spaces",
      env: { "FOOTLIGHT_CONDENSER_DB_TEST" => "unrelated_database" })
    assert status.success?
    row = execution_calls.fetch(0)
    assert_equal ["exec", "ruby", "script/support/run_local_tests.rb", "test/services/example_test.rb:42", "-n", "name with spaces"], row["args"]
    assert_equal "footlight_condenser_explicit_test", row["database"]
    assert_equal row["database"], row["alias"]
    assert_equal "test", row["rails_env"]
    assert_equal File.join(@root, "db/schema.rb"), row["schema"]
  end

  def test_explicit_reset_only_recreates_selected_database_before_running_tests
    _, _, status = run_script("--db", "footlight_condenser_reset_review_test", "--reset", "--", "test/example_test.rb")
    assert status.success?
    mutations = calls.select { |row| row["command"] == "psql" && !row["args"].last.start_with?("SELECT") }.map { |row| row["args"].last }
    assert_equal 'DROP DATABASE IF EXISTS "footlight_condenser_reset_review_test";', mutations[0]
    assert_equal 'CREATE DATABASE "footlight_condenser_reset_review_test" OWNER "' + Etc.getpwuid.name + '" TEMPLATE template0;', mutations[1]
    assert_match(/CREATE EXTENSION IF NOT EXISTS pg_stat_statements/, mutations[2])
    assert_equal ["db:schema:load"], execution_calls[0]["args"]
    assert_equal "bundle", execution_calls[1]["command"]
  end

  def test_rejects_unsafe_inputs_before_connecting
    [ ["--db", "footlight_condenser_production"], ["--db", 'footlight_condenser_x_test;DROP'],
      ["--pgport", "0"], ["--pgport", "65536"], ["--reset", "--status"], ["--migrate", "--reset"], ["--status", "--migrate"] ].each do |args|
      _, _, status = run_script(*args)
      assert_equal 2, status.exitstatus, args.inspect
    end
    [{ "DATABASE_URL" => "postgres://remote/db" }, { "PGHOST" => "remote.example" },
      { "PGHOSTADDR" => "203.0.113.9" }, { "PGUSER" => "not_this_user" }, { "RAILS_ENV" => "production" }].each do |env|
      _, _, status = run_script(env: env)
      assert_equal 2, status.exitstatus, env.inspect
    end
    assert_empty calls
  end

  def test_pg_hostaddr_is_rejected_before_any_reset_or_client_invocation
    %w[--status --reset].each do |mode|
      _, stderr, status = run_script(mode, env: { "PGHOSTADDR" => "203.0.113.9" })
      assert_equal 2, status.exitstatus, mode
      assert_match(/PGHOSTADDR/, stderr)
    end
    assert_empty calls
  end

  def test_empty_pg_hostaddr_is_scrubbed_from_all_database_clients
    _, _, status = run_script("--reset", "--", "test/example_test.rb",
      env: { "PGHOSTADDR" => "" })
    assert status.success?
    assert calls.any?
    assert calls.all? { |row| row["hostaddr"].nil? },
      "PGHOSTADDR must not reach psql or Rails, even when inherited as an empty string"
  end

  def test_branch_names_with_same_slug_get_different_databases
    first = run_script("--status", env: { "FAKE_BRANCH" => "fix/a-b" })[1]
    second = run_script("--status", env: { "FAKE_BRANCH" => "fix/a_b" })[1]
    refute_equal first[/db=(\S+)/, 1], second[/db=(\S+)/, 1]
  end

  def test_failed_tests_keep_their_exit_status
    _, _, status = run_script(env: { "FAKE_EXIT" => "37" })
    assert_equal 37, status.exitstatus
  end

  def test_explicit_loopback_uses_the_same_preflight_and_rejects_remote_or_reset_targets
    _, _, status = run_script("--pghost", "127.0.0.1", "--", "test/example_test.rb", env: { "PGHOST" => "127.0.0.1" })
    assert status.success?
    database_calls = calls.select { |row| row["command"] == "psql" }
    assert_equal 5, database_calls.size
    assert database_calls.all? { |row| row["args"][row["args"].index("-h") + 1] == "127.0.0.1" }
    assert_equal 1, execution_calls.size
    assert_equal ["exec", "ruby", "script/support/run_local_tests.rb", "test/example_test.rb"], execution_calls.fetch(0)["args"]
    File.delete(@log)
    [["--pghost", "remote.example"], ["--pghost", "0.0.0.0"],
      ["--pghost", "127.0.0.1", "--reset"]].each do |args|
      _, _, status = run_script(*args)
      assert_equal 2, status.exitstatus
    end
    _, stderr, status = run_script("--pghost", "127.0.0.1", env: { "PGHOSTADDR" => "203.0.113.9" })
    assert_equal 2, status.exitstatus
    assert_match(/PGHOSTADDR/, stderr)
    assert_empty calls
  end

  def test_loopback_still_refuses_stale_schema_without_starting_rails
    _, stderr, status = run_script("--pghost", "127.0.0.1", env: { "FAKE_SHA" => "other-branch" })
    assert_equal 1, status.exitstatus
    assert_match(/schema checksum/, stderr)
    assert_empty execution_calls
  end

  def test_then_rest_runs_disjoint_stages_under_same_guard
    _, stderr, status = run_script("--then-rest", "--", "test/focus_test.rb")
    assert status.success?, stderr
    plan, first, second = execution_calls
    assert_equal 3, execution_calls.size
    assert_equal "script/support/test_partition.rb", plan["args"][2]
    assert_equal ["test/focus_test.rb"], first["args"].drop(3)
    assert_equal %w[test/other_test.rb test/third_test.rb], second["args"].drop(3)
    assert_equal %w[focused remaining], [first["phase"], second["phase"]]
    assert_equal first["database"], second["database"]
    assert_equal first["coverage_dir"], second["coverage_dir"]
    assert_match(/coverage\/then-rest\./, first["coverage_dir"])
    assert_match(/Both stages passed/, stderr)
  end

  def test_then_rest_stops_after_failed_focused_run_and_propagates_failure
    _, stderr, status = run_script("--then-rest", "--", "test/focus_test.rb", env: { "FAKE_FOCUSED_EXIT" => "37" })
    assert_equal 37, status.exitstatus
    assert_equal 2, execution_calls.size
    assert_match(/remaining suite NOT run/, stderr)
  end

  def test_then_rest_propagates_remaining_failure
    _, stderr, status = run_script("--then-rest", "--", "test/focus_test.rb", env: { "FAKE_REMAINING_EXIT" => "38" })
    assert_equal 38, status.exitstatus
    assert_equal 3, execution_calls.size
    refute_match(/Both stages passed/, stderr)
  end

  def test_then_rest_empty_remainder_does_not_start_an_unfiltered_suite
    _, stderr, status = run_script("--then-rest", "--", "test/focus_test.rb", env: { "FAKE_REMAINING" => "" })
    assert status.success?, stderr
    assert_equal 2, execution_calls.size
    assert_match(/no remaining test files/, stderr)
  end

  def test_then_rest_refuses_failed_plan_and_partial_test_selection
    _, _, status = run_script("--then-rest", "--", "test/focus_test.rb", env: { "FAKE_PLAN_EXIT" => "2" })
    assert_equal 2, status.exitstatus
    assert_equal 1, execution_calls.size
    File.delete(@log)
    [[], ["test/focus_test.rb:1"], ["test/focus_test.rb", "-n", "example"], ["test"], ["test/missing_test.rb"]].each do |args|
      _, _, status = run_script("--then-rest", "--", *args)
      assert_equal 2, status.exitstatus, args.inspect
    end
    assert_empty calls
  end

  def test_migrate_only_runs_guarded_entrypoint_without_reset_or_tests
    stdout, stderr, status = run_script("--migrate")
    assert status.success?, stderr
    assert_match(/READY/, stdout)
    assert_equal [["exec", "ruby", "script/support/migrate_local_test_database.rb"]], execution_calls.map { |row| row["args"] }
    assert calls.select { |row| row["command"] == "psql" }.all? { |row| row["args"].last.start_with?("SELECT") }
  end

  def test_migrate_then_rest_uses_one_lock_and_stops_on_failed_migration
    _, stderr, status = run_script("--migrate", "--then-rest", "--", "test/focus_test.rb")
    assert status.success?, stderr
    assert_equal %w[script/support/migrate_local_test_database.rb script/support/test_partition.rb script/support/run_local_tests.rb script/support/run_local_tests.rb], execution_calls.map { |row| row["args"][2] }
    File.delete(@log)
    _, _, status = run_script("--migrate", "--then-rest", "--", "test/focus_test.rb", env: { "FAKE_EXIT" => "19" })
    assert_equal 19, status.exitstatus
    assert_equal 1, execution_calls.size
  end

  def test_busy_database_is_not_reset
    db = "footlight_condenser_busy_test"
    dir = File.join(@root, "condenser-local-tests-#{Process.uid}")
    FileUtils.mkdir_p(dir)
    File.open(File.join(dir, "5433-#{db}.lock"), "w") do |file|
      file.flock(File::LOCK_EX)
      _, stderr, status = run_script("--db", db, "--reset")
      assert_equal 1, status.exitstatus
      assert_match(/Another local test run/, stderr)
      assert_empty calls
    end
  end
end
