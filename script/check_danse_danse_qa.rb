# frozen_string_literal: true

# Invoke ONLY through: bash script/run_danse_danse_qa.sh --db NAME --pgport PORT
#
# No settings, event records, statements or import jobs are changed by this script.
# Fetching live pages may populate the ordinary fetch cache.
require "json"

abort "Use bash script/run_danse_danse_qa.sh (explicit local QA database and port required)" unless
  Rails.env.development? && ENV["CONDENSER_DANSE_DANSE_QA_DB"].present?

# Verify the live connection itself, not only the shell's selected environment.
expected = ENV.fetch("CONDENSER_DANSE_DANSE_QA_DB")
actual = ActiveRecord::Base.connection.select_one(<<~SQL)
  SELECT current_database() AS database, current_user AS owner,
    current_setting('port') AS port,
    (inet_server_addr() IS NULL OR inet_server_addr() IN ('127.0.0.1', '::1')) AS local_connection
SQL
abort "Refusing unexpected QA database connection" unless
  actual["database"] == expected &&
  actual["owner"] == ENV.fetch("PGUSER") &&
  actual["port"] == ENV.fetch("PGPORT") &&
  actual["local_connection"] &&
  ActiveRecord::Base.connection.raw_connection.host == ENV.fetch("PGHOST")

website = Website.find_by!(seedurl: "dansedansetest-ca")
unless ResourceLists::DanseDanseKeyedPreview.eligible?(website)
  abort "Danse Danse QA acceptance requires the original-site-linked, unscheduled shadow QA copy"
end

result = ResourceLists::DanseDanseQaAcceptance.call(website: website)
puts JSON.pretty_generate(result.to_h)
exit(result.passed? ? 0 : 1)
