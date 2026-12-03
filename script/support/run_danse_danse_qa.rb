# frozen_string_literal: true

# Same safe preboot pattern as script/support/run_local_tests.rb:
# verify the explicitly selected database before Rails initializers connect.
abort "Use script/run_danse_danse_qa.sh" unless
  ENV["RAILS_ENV"] == "development" &&
  ENV["CONDENSER_DANSE_DANSE_QA_DB"].to_s.match?(/\A[a-zA-Z0-9_-]+\z/)

require_relative "../../config/boot"
require_relative "../../config/application"

expected = ENV.fetch("CONDENSER_DANSE_DANSE_QA_DB")
configured = Rails.application.config.database_configuration.fetch("development").fetch("database")
abort "Refusing development DB configuration #{configured.inspect}; expected #{expected.inspect}" unless configured == expected

require_relative "../../config/environment"
if ARGV == ["--inspect"]
  load Rails.root.join("script/inspect_danse_danse_qa.rb")
elsif ARGV == ["--snapshot"]
  load Rails.root.join("script/export_danse_danse_parity_snapshot.rb")
elsif ARGV.empty?
  load Rails.root.join("script/check_danse_danse_qa.rb")
else
  abort "Unsupported Danse Danse QA arguments"
end
