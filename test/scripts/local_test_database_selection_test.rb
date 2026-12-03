# frozen_string_literal: true

require "minitest/autorun"
require "erb"
require "yaml"

class LocalTestDatabaseSelectionTest < Minitest::Test
  CONFIG = File.expand_path("../../config/database.yml", __dir__)
  SENTINEL = "footlight_condenser_guarded_branch_test"

  def database_for(sentinel:, legacy:, underscored: nil)
    original = %w[CONDENSER_LOCAL_TEST_DB FOOTLIGHT_CONDENSER_DB_TEST FOOTLIGHT-CONDENSER-DB_TEST].to_h { |name| [name, ENV[name]] }
    ENV["CONDENSER_LOCAL_TEST_DB"] = sentinel
    ENV["FOOTLIGHT-CONDENSER-DB_TEST"] = legacy
    ENV["FOOTLIGHT_CONDENSER_DB_TEST"] = underscored
    rendered = ERB.new(File.read(CONFIG)).result
    YAML.safe_load(rendered, aliases: true).fetch("test").fetch("database")
  ensure
    original&.each { |name, value| ENV[name] = value }
  end

  def test_runner_sentinel_takes_precedence_over_legacy_test_variable
    assert_equal SENTINEL, database_for(sentinel: SENTINEL, legacy: "footlight-condenser_test", underscored: "other_test")
  end

  def test_legacy_selection_remains_supported_without_runner
    assert_equal "legacy_test", database_for(sentinel: nil, legacy: "legacy_test")
  end

  def test_underscored_selection_is_supported_and_precedes_the_hyphenated_alias
    assert_equal "underscored_test", database_for(sentinel: nil, legacy: "legacy_test", underscored: "underscored_test")
  end

  def test_unchanged_default_when_no_explicit_runner_or_legacy_setting
    assert_equal "footlight-condenser_test", database_for(sentinel: nil, legacy: nil)
  end
end
