# frozen_string_literal: true

# Used only by script/upgrade_danse_danse_qa.sh, after local identity checks,
# a verified pg_dump backup and explicit --apply. Run ONE reviewed migration.
allowed = %w[20261130090000 20261130100000].freeze
version = ARGV.fetch(0, nil)
abort "Only the two reviewed Danse Danse QA migrations are allowed" unless
  allowed.include?(version) && ARGV.length == 1 &&
  ENV["RAILS_ENV"] == "development" &&
  ENV["CONDENSER_DANSE_DANSE_QA_MIGRATE"] == "authorized" &&
  ENV["CONDENSER_DANSE_DANSE_QA_DB"].to_s.match?(/\A[a-zA-Z0-9_-]+\z/)

require_relative "../../config/boot"
require_relative "../../config/application"

expected = ENV.fetch("CONDENSER_DANSE_DANSE_QA_DB")
configured = Rails.application.config.database_configuration.fetch("development").fetch("database")
abort "Refusing database configuration #{configured.inspect}; expected #{expected.inspect}" unless configured == expected

require_relative "../../config/environment"

connection = ActiveRecord::Base.connection
actual = connection.select_one(<<~SQL)
  SELECT current_database() AS database, current_user AS owner,
    current_setting('port') AS port,
    (inet_server_addr() IS NULL OR inet_server_addr() IN ('127.0.0.1', '::1')) AS local_connection
SQL
abort "Refusing unexpected QA database connection" unless
  actual["database"] == expected && actual["owner"] == ENV.fetch("PGUSER") &&
  actual["port"] == ENV.fetch("PGPORT") && actual["local_connection"] &&
  connection.raw_connection.host == ENV.fetch("PGHOST")

website = Website.find_by!(seedurl: "dansedansetest-ca")
abort "Refusing non-QA website" unless ResourceLists::DanseDanseKeyedPreview.eligible?(website)
abort "Migration already recorded: #{version}" if connection.select_value(
  "SELECT 1 FROM schema_migrations WHERE version = #{connection.quote(version)} LIMIT 1"
)

# MigrationContext#run applies ONLY this version; unlike db:migrate it does
# not implicitly apply unrelated pending migrations.
context = ActiveRecord::MigrationContext.new(Rails.root.join("db/migrate").to_s)
context.run(:up, version.to_i)
abort "Migration receipt missing after #{version}" unless connection.select_value(
  "SELECT 1 FROM schema_migrations WHERE version = #{connection.quote(version)} LIMIT 1"
)
puts "Applied reviewed migration #{version} to #{expected}"
