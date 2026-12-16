# frozen_string_literal: true

require "digest"
require "open3"
require "stringio"
require_relative "schema_structure"
require_relative "active_database_config"

expected = ENV["CONDENSER_LOCAL_TEST_DB"]
abort "Use script/run_local_tests.sh --migrate" unless ENV["RAILS_ENV"] == "test" &&
  expected&.match?(/\Afootlight_condenser_[A-Za-z0-9_]+_test\z/) && expected.bytesize <= 63 &&
  ["/var/run/postgresql", "127.0.0.1"].include?(ENV["PGHOST"]) && ENV["PGHOSTADDR"].nil?
abort "Refusing connection overrides" if ENV["DATABASE_URL"].to_s != "" || ENV["TEST_DATABASE_URL"].to_s != ""

# Inspect the migration inputs before booting Rails or opening a database.
def git_output(*args)
  out, err, status = Open3.capture3("git", *args)
  raise ArgumentError, "Git verification failed: #{err.strip}" unless status.success?
  out
end

abort "Refusing uncommitted schema or migration inputs; inspect git status -- db/schema.rb db/migrate" unless
  git_output("status", "--porcelain", "--untracked-files=all", "--", "db/schema.rb", "db/migrate").empty?

require_relative "../../config/boot"
require_relative "../../config/application"
configured = Rails.application.config.database_configuration.fetch("test").fetch("database")
abort "Refusing mismatched preboot test database" unless configured == expected
Rails.application.config.active_record.maintain_test_schema = false
Rails.application.config.active_record.dump_schema_after_migration = false
require_relative "../../config/environment"

def schema_dump(pool)
  stream = StringIO.new
  ActiveRecord::SchemaDumper.dump(pool, stream)
  stream.string
end

begin
  structure = CondenserLocalTest::SchemaStructure
  path = Rails.root.join("db/schema.rb")
  target = File.binread(path)
  abort "Refusing uncommitted schema.rb changes; inspect git diff -- db/schema.rb first" unless target == git_output("show", "HEAD:db/schema.rb")
  target_version = structure.version(target)
  pool = ActiveRecord::Base.connection_pool
  CondenserLocalTest::ActiveDatabaseConfig.validate!(config: pool.db_config, expected: expected)
  pool.with_connection do |connection|
    actual = connection.select_one(<<~SQL)
      SELECT current_database() AS database, current_user AS owner,
        current_setting('port') AS port,
        (inet_server_addr() IS NULL OR inet_server_addr() IN ('127.0.0.1', '::1')) AS local_connection,
        EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements') AS extension,
        pg_get_userbyid(datdba) = current_user AS owns_database
      FROM pg_database WHERE datname = current_database()
    SQL
    abort "Refusing unexpected test database connection" unless actual["database"] == expected &&
      actual["owner"] == ENV.fetch("PGUSER") && actual["port"] == ENV.fetch("PGPORT") &&
      actual["local_connection"] && actual["owns_database"] && connection.raw_connection.host == ENV.fetch("PGHOST")
    abort "Missing pg_stat_statements or test metadata tables; use explicit initialization" unless actual["extension"] &&
      connection.data_source_exists?("schema_migrations") && connection.data_source_exists?("ar_internal_metadata")
    metadata = pool.internal_metadata
    abort "Refusing non-test database metadata" unless metadata[:environment] == "test"
    context = pool.migration_context
    current = context.current_version
    abort "Refusing downgrade from #{current} to #{target_version}" if current > target_version
    old_sha, old_rails_sha = metadata[:condenser_test_schema_sha], metadata[:schema_sha1]
    abort "Missing previous guarded fingerprints" unless old_sha&.match?(/\A[0-9a-f]{64}\z/) && old_rails_sha&.match?(/\A[0-9a-f]{40}\z/)

    # The previous schema must be a committed ancestor, not merely a matching
    # migration number or a fingerprint copied from an unrelated branch.
    baseline = nil
    git_output("log", "--format=%H", "HEAD", "--", "db/schema.rb").lines.each do |commit|
      candidate = git_output("show", "#{commit.strip}:db/schema.rb")
      if Digest::SHA256.hexdigest(candidate) == old_sha && Digest::SHA1.hexdigest(candidate) == old_rails_sha
        baseline = candidate
        break
      end
    end
    # Explicit recovery only: a saved local schema dump may have different
    # bytes from its committed ancestor while describing the same structure.
    # Require the exact saved Git object, both original hashes, an ancestor
    # parent, and structural equivalence. Never rewrite fingerprints here.
    if baseline.nil? && (saved = ENV["CONDENSER_PREVIOUS_SCHEMA_STASH"]).present?
      abort "Expected full stash commit SHA" unless saved.match?(/\A[0-9a-f]{40}\z/)
      parents = git_output("show", "-s", "--format=%P", saved).split
      abort "Expected a stash commit with an ancestor base" unless parents.size.in?(2..3) &&
        git_output("merge-base", "HEAD", parents.first).strip == parents.first
      candidate = git_output("show", "#{saved}:db/schema.rb")
      ancestor = git_output("show", "#{parents.first}:db/schema.rb")
      abort "Saved schema does not match both existing fingerprints" unless
        Digest::SHA256.hexdigest(candidate) == old_sha && Digest::SHA1.hexdigest(candidate) == old_rails_sha
      abort "Saved schema/base migration versions disagree" unless
        structure.version(candidate) == current && structure.version(ancestor) == current
      structure.verify!(ancestor, candidate, label: "Saved local schema versus committed ancestor")
      baseline = candidate
      puts "Verified saved schema #{saved} against ancestor #{parents.first}; checking live structure next."
    end
    abort "Previous fingerprints do not identify a committed ancestor schema; refusing migration" unless baseline
    abort "Previous schema version disagrees with migration history; refusing migration" unless structure.version(baseline) == current
    structure.verify!(baseline, schema_dump(pool), label: "Before migration")

    versions = context.migrations.map(&:version)
    applied = context.get_all_versions
    pending = versions - applied
    abort "Migration history is incompatible with this checkout" if (applied - versions).any? ||
      pending.any? { |version| version <= current || version > target_version } ||
      versions.max != target_version
    abort "Missing forward migration path" if current < target_version && pending.empty?
    unless pending.empty?
      puts "Migrating #{expected}: #{current} -> #{target_version} (#{pending.size} forward migration(s); no database reset)"
      # MigrationContext performs forward migrations without the Rails task's
      # schema dump or test:prepare side effects.
      context.migrate(target_version)
    end
    abort "Migration version or pending migration mismatch" unless context.current_version == target_version && (versions - context.get_all_versions).empty?
    abort "Committed schema changed during migration" unless File.binread(path) == target
    structure.verify!(target, schema_dump(pool), label: "After migration")
    connection.transaction do
      metadata[:schema_sha1] = Digest::SHA1.hexdigest(target)
      metadata[:condenser_test_schema_sha] = Digest::SHA256.hexdigest(target)
    end
    puts "Verified schema #{target_version}; both fingerprints certified. db/schema.rb unchanged."
  end
rescue ArgumentError => error
  abort error.message
end
