# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../script/support/active_database_config"

class ActiveDatabaseConfigTest < Minitest::Test
  DatabaseConfig = Struct.new(:env_name, :name, :adapter, :database, keyword_init: true)
  EXPECTED = "footlight_condenser_example_test"

  def configuration(env: "test", name: "primary", adapter: "postgresql", database: EXPECTED)
    DatabaseConfig.new(env_name: env, name: name, adapter: adapter, database: database)
  end

  def test_accepts_the_active_connection_for_the_expected_test_database
    cfg = configuration
    assert_same cfg, CondenserLocalTest::ActiveDatabaseConfig.validate!(config: cfg, expected: EXPECTED)
  end

  def test_does_not_require_primary_connection_name
    cfg = configuration(name: "primary_replica")
    assert_same cfg, CondenserLocalTest::ActiveDatabaseConfig.validate!(config: cfg, expected: EXPECTED)
  end

  def test_rejects_missing_config
    assert_raises(ArgumentError) do
      CondenserLocalTest::ActiveDatabaseConfig.validate!(config: nil, expected: EXPECTED)
    end
  end

  def test_rejects_wrong_database_even_with_correct_environment_and_adapter
    error = assert_raises(ArgumentError) do
      CondenserLocalTest::ActiveDatabaseConfig.validate!(
        config: configuration(database: "other_test"), expected: EXPECTED)
    end
    assert_match(/other_test/, error.message)
  end

  def test_rejects_wrong_environment
    assert_raises(ArgumentError) do
      CondenserLocalTest::ActiveDatabaseConfig.validate!(
        config: configuration(env: "development"), expected: EXPECTED)
    end
  end

  def test_rejects_non_postgresql
    assert_raises(ArgumentError) do
      CondenserLocalTest::ActiveDatabaseConfig.validate!(
        config: configuration(adapter: "sqlite3"), expected: EXPECTED)
    end
  end
end
