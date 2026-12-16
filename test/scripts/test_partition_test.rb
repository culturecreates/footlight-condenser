# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"

class TestPartitionTest < Minitest::Test
  PLANNER = File.expand_path("../../script/support/test_partition.rb", __dir__)

  def with_test_tree
    Dir.mktmpdir("condenser-test-partition-") do |root|
      %w[test/one_test.rb test/services/two_test.rb test/system/browser_test.rb test/fixtures/fixture_test.rb
        test/dummy/dummy_test.rb test/isolation/assets/node_modules/example_test.rb test/support/helper.rb].each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), "")
      end
      yield root
    end
  end

  def plan(root, *paths, env: {})
    Open3.capture3({ "DEFAULT_TEST" => nil, "DEFAULT_TEST_EXCLUDE" => nil }.merge(env), RbConfig.ruby, PLANNER, *paths, chdir: root)
  end

  def test_remaining_matches_rails_default_discovery
    with_test_tree do |root|
      stdout, stderr, status = plan(root, "test/one_test.rb")
      assert status.success?, stderr
      assert_equal ["test/services/two_test.rb"], stdout.lines.map(&:chomp)
      stdout, stderr, status = plan(root, "test/one_test.rb", "test/services/two_test.rb")
      assert status.success?, stderr
      assert_empty stdout
    end
  end

  def test_invalid_focus_or_discovery_override_is_rejected
    with_test_tree do |root|
      [[], ["test/one_test.rb:1"], ["test/one_test.rb", "test/one_test.rb"], ["test/system/browser_test.rb"],
        ["test/unknown_test.rb"], ["test/services"]].each do |args|
        _, _, status = plan(root, *args)
        assert_equal 2, status.exitstatus, args.inspect
      end
      _, _, status = plan(root, "test/one_test.rb", env: { "DEFAULT_TEST" => "test/one_test.rb" })
      assert_equal 2, status.exitstatus
    end
  end
end
