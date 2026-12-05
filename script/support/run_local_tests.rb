# frozen_string_literal: true

# Only script/run_local_tests.sh should invoke this entrypoint. Use Rails' test
# discovery and reporters, without TestCommand's destructive test:prepare task.
abort "Use script/run_local_tests.sh" unless ENV["CONDENSER_LOCAL_TEST_DB"]&.match?(/\Afootlight_condenser_[A-Za-z0-9_]+_test\z/)

require_relative "../../config/boot"
require "rails/test_unit/runner"
require "rails/test_unit/reporter"
Rails::TestUnit::Runner.parse_options(ARGV)
abort "Only the test environment is permitted" unless ENV["RAILS_ENV"] == "test"

require_relative "../../config/application"
# Verify the ERB-resolved test target before Rails initializers can connect.
# This also diagnoses missing test DB environment propagation without ever
# falling through to the legacy footlight-condenser_test database.
configured_test_db = Rails.application.config.database_configuration.fetch("test").fetch("database")
abort "Refusing mismatched preboot test database: #{configured_test_db}; expected #{ENV.fetch("CONDENSER_LOCAL_TEST_DB")}" unless
  configured_test_db == ENV.fetch("CONDENSER_LOCAL_TEST_DB")
Rails.application.config.active_record.maintain_test_schema = false

# Run before rails/test_help installs autorun or loads fixtures. Check again in
# the actual Rails process, including its own schema fingerprint and migrations.
Rails.application.config.after_initialize do
  expected = ENV.fetch("CONDENSER_LOCAL_TEST_DB")
  require_relative "active_database_config"
  begin
    active_db_config = CondenserLocalTest::ActiveDatabaseConfig.validate!(
      config: ActiveRecord::Base.connection_db_config, expected: expected)
  rescue ArgumentError => error
    abort error.message
  end

  actual = ActiveRecord::Base.connection.select_one(<<~SQL)
    SELECT current_database() AS database, current_user AS owner,
      current_setting('port') AS port,
      (inet_server_addr() IS NULL OR inet_server_addr() IN ('127.0.0.1', '::1')) AS local_connection,
      EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements') AS extension
  SQL
  abort "Refusing unexpected test database connection" unless actual["database"] == expected &&
    actual["owner"] == ENV.fetch("PGUSER") && actual["port"] == ENV.fetch("PGPORT") && actual["local_connection"] &&
    ActiveRecord::Base.connection.raw_connection.host == ENV.fetch("PGHOST")
  abort "pg_stat_statements is missing; use explicit --reset" unless actual["extension"]

  tasks = ActiveRecord::Tasks::DatabaseTasks
  abort "Rails schema differs; automatic preparation refused" unless tasks.schema_up_to_date?(active_db_config)
  ActiveRecord::Migration.check_all_pending!
end

$LOAD_PATH.unshift(Rails.root.join("test").to_s)
require_relative "../../test/test_helper"
Rails::TestUnit::Runner.run(ARGV)
