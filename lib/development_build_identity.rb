# frozen_string_literal: true

require "open3"
require "time"

# Snapshot at boot, not on each request: a later checkout must not silently
# relabel an already running process. Development can reload Ruby/views, so
# this is the boot checkout, not a guarantee of an immutable build.
module DevelopmentBuildIdentity
  def self.capture(root)
    root = root.to_s
    revision = git(root, "rev-parse", "--verify", "HEAD")
    branch = git(root, "symbolic-ref", "--quiet", "--short", "HEAD")
    status = git(root, "status", "--porcelain", "--untracked-files=no")
    {
      worktree: root, branch: branch || (revision ? "detached HEAD" : "unknown"),
      revision: revision, short_revision: revision&.slice(0, 8),
      tracked_changes: status.nil? ? "unknown" : status.empty? ? "clean" : "modified",
      booted_at: Time.now.utc.iso8601
    }.freeze
  end

  def self.git(root, *args)
    output, _, status = Open3.capture3({ "GIT_DIR" => nil, "GIT_WORK_TREE" => nil, "GIT_INDEX_FILE" => nil },
      "git", "-C", root, *args)
    output.strip if status.success?
  rescue SystemCallError
    nil
  end
  private_class_method :git
end
