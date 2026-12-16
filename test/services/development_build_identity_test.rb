# frozen_string_literal: true

require "test_helper"
require Rails.root.join("lib/development_build_identity").to_s
require "tmpdir"

class DevelopmentBuildIdentityTest < ActiveSupport::TestCase
  test "captures branch and commit from requested worktree and remains a boot snapshot" do
    Dir.mktmpdir("condenser-build-") do |root|
      git = ->(*args) { system("git", "-C", root, *args, out: File::NULL, err: File::NULL) }
      assert git.call("init", "-b", "qa-build")
      File.write(File.join(root, "sample"), "first")
      assert git.call("add", "sample")
      assert git.call("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "--no-gpg-sign", "-m", "initial")
      first = DevelopmentBuildIdentity.capture(root)
      assert_equal "qa-build", first[:branch]
      assert_match(/\A[0-9a-f]{8}\z/, first[:short_revision])
      assert_equal "clean", first[:tracked_changes]
      File.write(File.join(root, "sample"), "changed")
      assert_equal "modified", DevelopmentBuildIdentity.capture(root)[:tracked_changes]
      assert_equal "clean", first[:tracked_changes]
      assert git.call("checkout", "--detach")
      assert_equal "detached HEAD", DevelopmentBuildIdentity.capture(root)[:branch]
    end
  end

  test "missing repository remains an explicit unknown without preventing boot" do
    Dir.mktmpdir("condenser-no-build-") do |root|
      build = DevelopmentBuildIdentity.capture(root)
      assert_nil build[:revision]
      assert_equal "unknown", build[:branch]
      assert_equal "unknown", build[:tracked_changes]
    end
  end
end
