# frozen_string_literal: true
require "pg"
require "etc"
require "open3"

module BilingualAcceptance
  class Database
    CORE = %w[websites webpages sources statements properties rdfs_classes jsonld_outputs].freeze
    attr_reader :host, :port, :tag, :original, :work, :cache_db, :evidence
    def initialize(tag:, host:, port:, executor_loopback: false)
      raise ArgumentError, "Invalid acceptance tag" unless tag.match?(/\A[a-z0-9_]{1,18}\z/)
      raise ArgumentError, "Unsafe inherited database override" if %w[PGHOSTADDR DATABASE_URL TEST_DATABASE_URL PGSERVICE PGSERVICEFILE PGOPTIONS PGDATABASE].any? { |key| ENV[key].present? }
      raise ArgumentError, "Local socket required (executor loopback must be explicit)" unless host.start_with?("/") || (executor_loopback && host == "127.0.0.1")
      raise ArgumentError, "Invalid PostgreSQL port" unless port.to_s.match?(/\A\d{1,5}\z/) && port.to_i.between?(1, 65_535)
      @host, @port, @tag = host, port.to_i, tag
      @original = "footlight_condenser_acceptance_#{tag}_original"
      @work = "footlight_condenser_acceptance_#{tag}_work"
      @cache_db = "footlight_wringer_acceptance_#{tag}"
      @evidence = { "transport" => host.start_with?("/") ? "unix_socket" : "explicit_isolated_executor_loopback",
        "socket_plan_gate" => host.start_with?("/") ? "PASS" : "INCONCLUSIVE", "original_database" => original, "work_database" => work, "cache_database" => cache_db }
      with_connection("postgres") do |connection|
        row = connection.exec("SELECT current_user, current_setting('server_version_num') AS version, inet_server_addr()::text AS address").first
        raise ArgumentError, "Unexpected database owner/server" unless row["current_user"] == Etc.getpwuid.name && row["version"].to_i.between?(170000, 179999) && [nil, "127.0.0.1/32", "127.0.0.1"].include?(row["address"])
      end
    end
    def with_connection(name, readonly: false)
      connection = PG.connect(host: host, port: port, user: Etc.getpwuid.name, dbname: name)
      connection.exec("SET default_transaction_read_only=on") if readonly
      yield connection
    ensure
      connection&.close
    end
    def prepare!(inputs:, output:)
      @output = output
      raise ArgumentError, "Verified Condenser dump required" unless inputs.dump_available?
      [original, work, cache_db].each do |name|
        with_connection("postgres") do |connection|
          raise ArgumentError, "Acceptance target already exists; use a new tag" if connection.exec_params("SELECT 1 FROM pg_database WHERE datname=$1", [name]).ntuples.positive?
        end
      end
      toc = command!(%w[pg_restore --list] + [inputs.path("condenser-staging.dump")])
      File.write(File.join(output, "dump.toc"), toc)
      @evidence["archive_header"] = toc.lines.grep(/^; (Archive created|     Dumped)/).map(&:strip)
      schema_path = File.join(output, "private-schema.sql")
      command!(["pg_restore", "--schema-only", "--file", schema_path, inputs.path("condenser-staging.dump")])
      schema = File.read(schema_path)
      @evidence["sensitive_configuration_columns_present"] = schema.scan(/\b(?:api_key|access_token|password|credential|secret)\b/i).map(&:downcase).uniq.sort
      restore_disposable_archive!(original, inputs.path("condenser-staging.dump"), toc: toc)
      @evidence["original_before"] = signature(original)
      @evidence["original_schema"] = schema_info(original)
      with_connection(original, readonly: true) do |connection|
        @evidence["possible_sensitive_dsl_records"] = connection.exec("SELECT count(*) FROM sources WHERE algorithm_value ~* '(api[_-]?key|access[_-]?token|authorization|bearer|password|secret)' ").getvalue(0, 0).to_i
      end
      with_connection("postgres") { |connection| connection.exec("ALTER DATABASE #{connection.quote_ident(original)} SET default_transaction_read_only=on") }
      create_database(work, template: original)
      with_connection(work) do |connection|
        connection.exec("UPDATE websites SET schedule_every_days=NULL,schedule_time=NULL,monitorable=false")
        connection.exec("UPDATE ar_internal_metadata SET value='development' WHERE key='environment'")
      end
      create_database(cache_db)
      with_connection(cache_db) do |connection|
        connection.exec("CREATE TABLE acceptance_cache(uri text PRIMARY KEY, html text, http_response_code integer, scrape_date text, successful_refresh text)")
        connection.copy_data("COPY acceptance_cache FROM STDIN WITH (FORMAT csv, HEADER true)") do
          Zlib::GzipReader.open(inputs.path("wringer-selected-cache.csv.gz")) do |io|
            while (chunk = io.read(1024 * 1024))
              connection.put_copy_data(chunk)
            end
          end
        end
        raise "Cache row count mismatch" unless connection.exec("SELECT count(*) FROM acceptance_cache").getvalue(0, 0).to_i == 1457
      end
      with_connection("postgres") { |connection| connection.exec("ALTER DATABASE #{connection.quote_ident(cache_db)} SET default_transaction_read_only=on") }
      @evidence["cache_rows"] = 1457
      evidence
    end
    def prepare_qa!(inputs:, output:)
      @output = output
      expected = inputs.manifest.dig("placedesarts-qa-local.dump", "status")
      raise ArgumentError, "Verified operator QA dump required" unless expected == "PASS"
      [original, work].each do |name|
        with_connection("postgres") do |connection|
          raise ArgumentError, "QA target exists; choose a new tag" if connection.exec_params("SELECT 1 FROM pg_database WHERE datname=$1", [name]).ntuples.positive?
        end
      end
      restore_disposable_archive!(original, inputs.path("placedesarts-qa-local.dump"))
      evidence["original_before"] = signature(original)
      with_connection("postgres") { |connection| connection.exec("ALTER DATABASE #{connection.quote_ident(original)} SET default_transaction_read_only=on") }
      create_database(work, template: original)
      with_connection(work) do |connection|
        connection.exec("UPDATE websites SET schedule_every_days=NULL,schedule_time=NULL,monitorable=false")
        connection.exec("UPDATE ar_internal_metadata SET value='development' WHERE key='environment'")
      end
      command!([RbConfig.ruby, "bin/rails", "db:migrate"], env: env_for(work).merge("SCHEMA" => File.join(output, "private-qa-schema.rb")))
      evidence
    end
    def signature(name)
      with_connection(name, readonly: true) do |connection|
        CORE.to_h do |table|
          value = connection.exec("SELECT count(*) AS rows, md5(COALESCE(string_agg(md5(t::text), '' ORDER BY id),'')) AS digest FROM #{connection.quote_ident(table)} t").first
          [table, value]
        end
      end
    end
    def schema_info(name)
      with_connection(name, readonly: true) do |connection|
        { "latest_migration" => connection.exec("SELECT max(version) FROM schema_migrations").getvalue(0, 0),
          "tables" => connection.exec("SELECT table_name FROM information_schema.tables WHERE table_schema='public' ORDER BY table_name").map { |row| row["table_name"] },
          "server_version" => connection.exec("SHOW server_version").getvalue(0, 0) }
      end
    end
    def verify_unchanged!
      @evidence["original_after"] = signature(original)
      @evidence["original_unchanged"] = evidence.fetch("original_before") == evidence.fetch("original_after") ? "PASS" : "FAIL"
      raise "Original snapshot changed" unless evidence["original_unchanged"] == "PASS"
    end
    def env_for(name)
      { "PGHOST" => host, "PGPORT" => port.to_s, "PGUSER" => Etc.getpwuid.name,
        "RAILS_ENV" => "development", "DISABLE_SPRING" => "1",
        "FOOTLIGHT_CONDENSER_DB_DEV" => name, "FOOTLIGHT-CONDENSER-DB_DEV" => name,
        "DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil }
    end
    def command!(arguments, env: {}, chdir: Dir.pwd)
      text, error, status = Open3.capture3(env_for("postgres").merge(env), *arguments, chdir: chdir)
      File.open(File.join(@output, "private-subprocess.log"), "a", 0o600) { |file| file.write(error) } if @output && error.present?
      raise "Acceptance subprocess failed: #{arguments.first} (private diagnostics withheld)" unless status.success?
      text
    end
    private
    # Install the superuser-only extension in a newly created disposable DB,
    # then omit only its CREATE/COMMENT TOC entries and plpgsql's owner-only
    # comment. Preserve all application schema, data and other comments.
    def self.filtered_restore_toc(toc)
      lines = toc.lines
      extension = /\A\d+;.*\bEXTENSION - pg_stat_statements(?:\s|$)/
      comment = /\A\d+;.*\bCOMMENT - EXTENSION (?:pg_stat_statements|plpgsql)(?:\s|$)/
      required = lines.any? { |line| line.match?(extension) }
      [lines.map { |line| line.match?(extension) || line.match?(comment) ? ";#{line}" : line }.join, required]
    end
    def restore_disposable_archive!(name, archive, toc: nil)
      raise ArgumentError, "Not a fresh acceptance original database" unless
        name.match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_original\z/)
      list, extension_required = self.class.filtered_restore_toc(toc || command!(["pg_restore", "--list", archive]))
      restore_list = File.join(@output, "private-restore-#{name}.toc")
      File.write(restore_list, list, mode: "w", perm: 0o600)
      create_database(name)
      if extension_required
        bootstrap_statistics_extension!(name)
        with_connection(name, readonly: true) do |connection|
          raise "pg_stat_statements bootstrap not confirmed" unless
            connection.exec("SELECT 1 FROM pg_extension WHERE extname='pg_stat_statements'").ntuples == 1
        end
      end
      command!(["pg_restore", "--no-owner", "--no-privileges", "--single-transaction", "--exit-on-error",
        "--use-list", restore_list, "-d", name, archive])
    end
    def bootstrap_statistics_extension!(name)
      raise ArgumentError, "Not an acceptance original database" unless name == original
      if host.start_with?("/")
        command!(["sudo", "-u", "postgres", "psql", "-X", "-v", "ON_ERROR_STOP=1",
          "-h", host, "-p", port.to_s, "-U", "postgres", "-d", name,
          "-c", "CREATE EXTENSION IF NOT EXISTS pg_stat_statements WITH SCHEMA public;"])
      else
        raise ArgumentError, "Explicit executor loopback required" unless host == "127.0.0.1" &&
          evidence["transport"] == "explicit_isolated_executor_loopback"
        with_connection(name) do |connection|
          row = connection.exec("SELECT r.rolsuper, pg_get_userbyid(d.datdba) AS owner, current_user AS role " \
            "FROM pg_database d JOIN pg_roles r ON r.rolname=current_user WHERE d.datname=current_database()").first
          raise ArgumentError, "Executor bootstrap requires owned database and local superuser" unless
            row && row["rolsuper"] == "t" && row["owner"] == Etc.getpwuid.name && row["role"] == Etc.getpwuid.name
          connection.exec("CREATE EXTENSION IF NOT EXISTS pg_stat_statements WITH SCHEMA public")
        end
        evidence["extension_bootstrap"] = "owned_isolated_executor_database"
      end
    end
    def create_database(name, template: nil)
      with_connection("postgres") do |connection|
        query = "CREATE DATABASE #{connection.quote_ident(name)}"
        query += " TEMPLATE #{connection.quote_ident(template)}" if template
        connection.exec(query)
      end
    end
  end
end
