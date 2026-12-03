# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "json"

# No actual PostgreSQL or Rails: verify the script's guardrails and dispatch.
class UpgradeDanseDanseQaScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def setup
    @root = Dir.mktmpdir("qa-migrate-script-")
    %w[script commands db/migrate].each { |dir| FileUtils.mkdir_p(File.join(@root, dir)) }
    %w[upgrade_danse_danse_qa.sh run_danse_danse_qa.sh].each do |file|
      FileUtils.cp(File.join(ROOT, "script", file), File.join(@root, "script", file))
    end
    %w[20261130090000 20261130100000].each do |version|
      File.write(File.join(@root, "db/migrate", "#{version}_reviewed.rb"), "# test\n")
    end
    @log = File.join(@root, "calls.jsonl")
    @env = { "PATH" => "#{@root}/commands:#{ENV.fetch('PATH')}",
      "FAKE_LOG" => @log, "FAKE_MIGRATIONS" => "0", "FAKE_COLUMNS" => "0",
      "FAKE_TABLES" => "0", "PGHOSTADDR" => nil, "PGHOST" => nil,
      "DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil, "RAILS_ENV" => nil,
      "PGUSER" => nil, "CONDENSER_PGPORT" => nil }
    command("bash", <<~'RUBY')
      require "json"
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "bash", args: ARGV) }
      if ARGV.include?("--locate")
        puts "footlight_condenser_dansedanse_qa 5433"
      else
        puts "READY"
      end
    RUBY
    command("psql", <<~'RUBY')
      require "json"
      sql = ARGV.fetch(ARGV.index("-c") + 1)
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "psql", sql: sql) }
      if sql.include?("SELECT\n")
        puts [ENV.fetch("FAKE_MIGRATIONS"), ENV.fetch("FAKE_COLUMNS"), ENV.fetch("FAKE_TABLES")].join("|")
      elsif sql.include?("SELECT COUNT(*) FROM schema_migrations")
        puts ENV.fetch("FAKE_MIGRATIONS")
      else
        abort "Unexpected SQL"
      end
    RUBY
    command("pg_dump", <<~'RUBY')
      require "json"
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "pg_dump", args: ARGV) }
      File.binwrite(ARGV.fetch(ARGV.index("-f") + 1), "FAKE_BACKUP")
    RUBY
    command("pg_restore", <<~'RUBY')
      require "json"
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "pg_restore", args: ARGV) }
    RUBY
    command("bundle", <<~'RUBY')
      require "json"
      File.open(ENV.fetch("FAKE_LOG"), "a") { |f| f.puts JSON.generate(command: "bundle",
        args: ARGV, db: ENV["FOOTLIGHT_CONDENSER_DB_DEV"],
        authorized: ENV["CONDENSER_DANSE_DANSE_QA_MIGRATE"]) }
    RUBY
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def command(name, body)
    path = File.join(@root, "commands", name)
    File.write(path, "#!/usr/bin/env ruby\n#{body}\n")
    FileUtils.chmod(0o755, path)
  end

  def run_script(*args, env: {})
    # /usr/bin/bash must run the wrapper itself, while its internal "bash"
    # command is mocked to avoid touching real databases.
    Open3.capture3(@env.merge(env), "/usr/bin/bash", File.join(@root, "script/upgrade_danse_danse_qa.sh"), *args)
  end

  def calls
    File.exist?(@log) ? File.readlines(@log).map { |line| JSON.parse(line) } : []
  end

  def test_status_only_inspects_schema
    out, err, status = run_script("--status")
    assert status.success?, err
    assert_match(/PREPARED/, out)
    assert_equal %w[bash psql], calls.map { |entry| entry.fetch("command") }
  end

  def test_confirmation_is_required_before_even_discovery
    _, err, status = run_script("--apply")
    assert_equal 2, status.exitstatus
    assert_match(/Refusing without --confirm/, err)
    assert_empty calls
  end

  def test_partial_schema_refuses_migration
    _, err, status = run_script("--apply", "--confirm", "MIGRATE dansedansetest-ca",
      env: { "FAKE_COLUMNS" => "1" })
    assert_equal 1, status.exitstatus
    assert_match(/PARTIAL\/DRIFTED SCHEMA/, err)
    refute calls.any? { |entry| %w[pg_dump bundle].include?(entry["command"]) }
  end

  def test_clean_schema_is_backed_up_before_only_two_migrations
    out, err, status = run_script("--apply", "--confirm", "MIGRATE dansedansetest-ca")
    assert status.success?, err
    assert_match(/QA schema upgraded/, out)
    names = calls.map { |entry| entry.fetch("command") }
    assert_equal 1, names.count("pg_dump")
    assert_equal 1, names.count("pg_restore")
    assert_equal 2, names.count("bundle")
    assert_operator names.index("pg_dump"), :<, names.index("bundle")
    migrations = calls.select { |entry| entry["command"] == "bundle" }
    assert_equal %w[20261130090000 20261130100000], migrations.map { |entry| entry["args"].last }
    assert migrations.all? { |entry| entry["db"] == "footlight_condenser_dansedanse_qa" &&
      entry["authorized"] == "authorized" }
  end
end
