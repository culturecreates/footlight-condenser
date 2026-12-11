# frozen_string_literal: true

# Run explicitly on the isolated QA development database, with PostgreSQL
# read-only mode set BEFORE Rails boots. No network, refresh or receipt writes.
abort "Development QA only" unless Rails.env.development?
abort "Explicit QA database required" unless ENV["FOOTLIGHT_CONDENSER_DB_DEV"] == "footlight_condenser_dansedanse_qa"
abort "Local PostgreSQL socket on port 5433 required" unless ENV["PGHOST"] == "/var/run/postgresql" && ENV["PGPORT"] == "5433"
abort "Pass explicit numeric Website IDs" unless ARGV.any? && ARGV.all? { |id| id.match?(/\A[1-9]\d*\z/) }

connection = ActiveRecord::Base.connection
actual = connection.select_one(<<~SQL)
  SELECT current_database() AS database, current_setting('port') AS port,
    inet_server_addr() IS NULL AS socket_connection,
    current_setting('transaction_read_only') AS read_only
SQL
abort "Refusing unexpected or writable database connection" unless
  actual["database"] == ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV") &&
  actual["port"] == "5433" && actual["socket_connection"] &&
  actual["read_only"] == "on" && connection.raw_connection.host == ENV.fetch("PGHOST")

connection.transaction do
  connection.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
  as_of = Time.current
  ARGV.map(&:to_i).uniq.each do |id|
    report = Health::StatementAudit.call(website: Website.find(id), as_of: as_of)
    puts JSON.generate(report)
  end
end
