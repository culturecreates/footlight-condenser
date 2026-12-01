# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "json"

# Script-level safety contract; uses fake psql/bundle and no real PostgreSQL.
class RunDanseDanseQaScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def setup
    @root = Dir.mktmpdir("condenser-danse-selection-")
    %w[script commands].each { |dir| FileUtils.mkdir_p(File.join(@root, dir)) }
    FileUtils.cp(File.join(ROOT, "script/run_danse_danse_qa.sh"), File.join(@root, "script/run_danse_danse_qa.sh"))
    @log = File.join(@root, "calls.jsonl")
    @env = { "PATH" => "#{@root}/commands:#{ENV.fetch('PATH')}",
      "DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil, "PGHOST" => nil,
      "PGHOSTADDR" => nil, "PGUSER" => nil, "RAILS_ENV" => nil,
      "CONDENSER_PGPORT" => nil, "FAKE_LOG" => @log,
      "FAKE_ROWS" => "footlight-condenser_development",
      "FAKE_MATCHES" => "5432:footlight-condenser_development",
      "FAKE_PORTS" => "5432,5433" }
    executable("psql", <<~'RUBY')
      require "json"
      args = ARGV
      port = args.fetch(args.index("-p") + 1)
      database = args.fetch(args.index("-d") + 1)
      sql = args.fetch(args.index("-c") + 1)
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "psql", port: port,
        database: database, sql: sql, hostaddr: ENV["PGHOSTADDR"]) }
      exit 1 unless ENV.fetch("FAKE_PORTS").split(",").include?(port)
      if database == "postgres"
        puts ENV.fetch("FAKE_ROWS").split(",")
      elsif sql.include?("information_schema.columns c")
        puts ENV.fetch("FAKE_MISSING_COLUMNS", "")
      elsif sql.include?("information_schema.columns")
        puts "ready"
      elsif sql.include?("ar_internal_metadata")
        puts "development"
      elsif sql.include?("JOIN websites original")
        puts(ENV.fetch("FAKE_MATCHES").split(",").include?("#{port}:#{database}") ? "1" : "0")
      elsif sql.include?("to_regclass('public.' || required.name)")
        puts ENV.fetch("FAKE_MISSING_TABLES", "")
      elsif sql.include?("to_regclass('public.schema_migrations')")
        puts ENV.fetch("FAKE_MISSING_SCHEMA_MIGRATIONS", "")
      elsif sql.include?("FROM schema_migrations sm")
        puts ENV.fetch("FAKE_MISSING_MIGRATIONS", "")
      else
        abort "Unexpected database query"
      end
    RUBY
    executable("bundle", <<~'RUBY')
      require "json"
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "bundle",
        args: ARGV, db: ENV["FOOTLIGHT-CONDENSER-DB_DEV"],
        safe_db: ENV["FOOTLIGHT_CONDENSER_DB_DEV"],
        qa: ENV["CONDENSER_DANSE_DANSE_QA_DB"], port: ENV["PGPORT"],
        rails_env: ENV["RAILS_ENV"], host: ENV["PGHOST"]) }
    RUBY
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def executable(name, source)
    path = File.join(@root, "commands", name)
    File.write(path, "#!/usr/bin/env ruby\n#{source}\n")
    FileUtils.chmod(0o755, path)
  end

  def run_script(*args, env: {})
    Open3.capture3(@env.merge(env), "bash", File.join(@root, "script/run_danse_danse_qa.sh"), *args)
  end

  def calls
    File.exist?(@log) ? File.readlines(@log).map { |row| JSON.parse(row) } : []
  end

  def test_status_autodiscovers_unique_qa_copy_without_running_rails
    out, err, status = run_script("--status")
    assert status.success?, err
    assert_equal "READY\n", out
    assert_match(/database=footlight-condenser_development.*:5432/, err)
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_locate_identifies_old_schema_without_running_rails
    out, err, status = run_script("--locate", env: {
      "FAKE_MISSING_COLUMNS" => "resource_list_refresh_plan"
    })
    assert status.success?, err
    assert_equal "footlight-condenser_development 5432\n", out
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_locate_still_refuses_ambiguous_qa_databases
    _, err, status = run_script("--locate", env: {
      "FAKE_MATCHES" => "5432:footlight-condenser_development,5433:footlight-condenser_development"
    })
    assert_equal 1, status.exitstatus
    assert_match(/found 2/, err)
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_old_qa_schema_is_reported_not_ready_without_starting_rails
    out, err, status = run_script("--status", env: {
      "FAKE_MISSING_COLUMNS" => "resource_list_refresh_plan, auto_pair_events",
      "FAKE_MISSING_TABLES" => "resource_list_date_evidences"
    })
    assert_equal 1, status.exitstatus
    assert_empty out
    assert_match(/Missing Website columns: .*resource_list_refresh_plan/, err)
    assert_match(/Missing coordinated refresh tables: resource_list_date_evidences/, err)
    assert_match(/NOT READY: QA copy exists but its schema predates/, err)
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_missing_migration_receipts_block_rails
    _, err, status = run_script(env: { "FAKE_MISSING_MIGRATIONS" => "20261130090000" })
    assert_equal 1, status.exitstatus
    assert_match(/Missing required migrations: 20261130090000/, err)
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_normal_run_passes_only_verified_database_to_rails
    _, err, status = run_script
    assert status.success?, err
    calls_to_rails = calls.select { |call| call["command"] == "bundle" }
    assert_equal 1, calls_to_rails.size
    assert_equal "footlight-condenser_development", calls_to_rails.first["db"]
    assert_equal calls_to_rails.first["db"], calls_to_rails.first["qa"]
    assert_equal calls_to_rails.first["db"], calls_to_rails.first["safe_db"]
    assert_equal "5432", calls_to_rails.first["port"]
    assert_equal "development", calls_to_rails.first["rails_env"]
    assert_equal ["exec", "ruby", "script/support/run_danse_danse_qa.rb"], calls_to_rails.first["args"]
  end

  def test_inspect_uses_same_verified_database_and_read_only_entrypoint
    _, err, status = run_script("--inspect")
    assert status.success?, err
    runs = calls.select { |entry| entry["command"] == "bundle" }
    assert_equal 1, runs.size
    assert_equal "footlight-condenser_development", runs.first["safe_db"]
    assert_equal ["exec", "ruby", "script/support/run_danse_danse_qa.rb", "--inspect"], runs.first["args"]
  end

  def test_inspect_cannot_override_schema_gate
    _, err, status = run_script("--inspect", env: { "FAKE_MISSING_COLUMNS" => "resource_list_refresh_plan" })
    assert_equal 1, status.exitstatus
    assert_match(/NOT READY/, err)
    refute calls.any? { |entry| entry["command"] == "bundle" }
  end

  def test_snapshot_runs_only_through_verified_development_database
    _, err, status = run_script("--snapshot")
    assert status.success?, err
    executions = calls.select { |entry| entry["command"] == "bundle" }
    assert_equal 1, executions.length
    assert_equal "footlight-condenser_development", executions.first["safe_db"]
    assert_equal ["exec", "ruby", "script/support/run_danse_danse_qa.rb", "--snapshot"], executions.first["args"]
  end

  def test_snapshot_refuses_missing_feature_schema
    _, err, status = run_script("--snapshot", env: {
      "FAKE_MISSING_COLUMNS" => "resource_list_refresh_plan"
    })
    assert_equal 1, status.exitstatus
    assert_match(/NOT READY/, err)
    refute calls.any? { |entry| entry["command"] == "bundle" }
  end

  def test_no_match_fails_without_running_rails
    _, err, status = run_script(env: { "FAKE_MATCHES" => "" })
    assert_equal 1, status.exitstatus
    assert_match(/found 0/, err)
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_ambiguous_matches_refuse_with_port_and_database_details
    _, err, status = run_script(env: {
      "FAKE_MATCHES" => "5432:footlight-condenser_development,5433:footlight-condenser_development"
    })
    assert_equal 1, status.exitstatus
    assert_match(/found 2/, err)
    assert_match(/5432:footlight-condenser_development/, err)
    assert_match(/5433:footlight-condenser_development/, err)
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_manual_db_must_pass_same_identity_checks
    _, _, status = run_script("--db", "unrelated_qa", "--pgport", "5432")
    assert_equal 1, status.exitstatus
    refute calls.any? { |call| call["command"] == "bundle" }
  end

  def test_refuses_unsafe_environment_and_database_inputs_before_connecting
    [{ "PGHOSTADDR" => "203.0.113.9" }, { "DATABASE_URL" => "postgres://remote/db" },
      { "RAILS_ENV" => "production" }, { "PGHOST" => "remote.example" }].each do |env|
      File.delete(@log) if File.exist?(@log)
      _, _, status = run_script(env: env)
      assert_equal 2, status.exitstatus
      assert_empty calls
    end
    %w[footlight-condenser_production footlight_condenser_branch_test].each do |db|
      _, _, status = run_script("--db", db, "--pgport", "5432")
      assert_equal 2, status.exitstatus
    end
  end
end
