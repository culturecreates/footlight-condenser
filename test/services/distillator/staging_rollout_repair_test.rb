require "test_helper"

class Distillator::StagingRolloutRepairTest < ActiveSupport::TestCase
  setup do
    @old_runtime = ENV["DISTILLATOR_RUNTIME"]
    Website.update_all(distillator_mode: "shadow")
  end

  teardown do
    ENV["DISTILLATOR_RUNTIME"] = @old_runtime
  end

  test "dry run returns invalid website count and list without modifying rows" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    legacy = create_website_with_mode("repair-legacy", "legacy")
    blank = create_website_with_mode("repair-blank", "legacy")
    blank.update_column(:distillator_mode, "")
    active = create_website_with_mode("repair-active", "active")

    result = Distillator::StagingRolloutRepair.call

    assert_equal true, result.success?
    assert_equal true, result.dry_run
    assert_equal 2, result.invalid_count
    assert_equal 0, result.repaired_count
    assert_equal [], result.changed_websites
    assert_equal [legacy.id, blank.id].sort, result.unchanged_websites.map(&:id).sort
    assert_equal [legacy.id, blank.id].sort, result.websites.map(&:id).sort
    assert_equal "legacy", legacy.reload.distillator_mode
    assert_equal "", blank.reload.distillator_mode
    assert_equal "active", active.reload.distillator_mode
  end

  test "apply changes legacy blank internal and replay to shadow and leaves valid rows unchanged" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    legacy = create_website_with_mode("repair-apply-legacy", "legacy")
    blank = create_website_with_mode("repair-apply-blank", "legacy")
    blank.update_column(:distillator_mode, "")
    internal = create_website_with_mode("repair-apply-internal", "legacy")
    internal.update_column(:distillator_mode, "internal")
    replay = create_website_with_mode("repair-apply-replay", "legacy")
    replay.update_column(:distillator_mode, "replay")
    shadow = create_website_with_mode("repair-apply-shadow", "shadow")
    active = create_website_with_mode("repair-apply-active", "active")

    result = Distillator::StagingRolloutRepair.call(apply: true, actor: "test", reason: "Repair invalid staging sites")

    assert_equal true, result.success?
    assert_equal false, result.dry_run
    assert_equal true, result.applied
    assert_equal 4, result.invalid_count
    assert_equal 4, result.repaired_count
    assert_equal [legacy.id, blank.id, internal.id, replay.id].sort, result.changed_websites.map(&:id).sort
    assert_equal [], result.unchanged_websites
    assert_equal "shadow", legacy.reload.distillator_mode
    assert_equal "shadow", blank.reload.distillator_mode
    assert_equal "shadow", internal.reload.distillator_mode
    assert_equal "shadow", replay.reload.distillator_mode
    assert_equal "shadow", shadow.reload.distillator_mode
    assert_equal "active", active.reload.distillator_mode
    assert_equal 1, legacy.rollout_events.where(to_mode: "shadow").count
    assert_equal 1, internal.rollout_events.where(to_mode: "shadow").count
    assert_equal 1, replay.rollout_events.where(to_mode: "shadow").count
  end

  test "repair excludes inactive templates and QA copies and retains active non-Event dependencies" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    inactive = create_website_with_mode("dormant-publisher", "legacy")
    inactive.update!(operational_status: "inactive")
    template = create_website_with_mode("publisher-template", "legacy")
    template.update!(name: "Publisher template")
    qa = create_website_with_mode("publisher-copy", "legacy")
    qa.update!(test_copy_of_website: websites(:one))
    support = create_website_with_mode("publisher-RList", "legacy")
    entity = create_website_with_mode("publisher-places", "legacy")
    preview = Distillator::StagingRolloutRepair.call
    assert_equal [support.id, entity.id].sort, preview.websites.map(&:id).sort
    assert_equal Health::PortfolioScope.select(Website.all.to_a).size, preview.inspected_count
    assert_equal Website.count - preview.inspected_count, preview.excluded_counts.values.sum
    result = Distillator::StagingRolloutRepair.call(apply: true)
    assert result.success?
    assert_equal 2, result.repaired_count
    [inactive, template, qa].each do |site|
      assert_equal "legacy", site.reload.distillator_mode
      assert_equal 0, site.rollout_events.count
    end
    [support, entity].each { |site| assert_equal "shadow", site.reload.distillator_mode }
  end

  test "repair rechecks eligibility under lock before changing mode" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    site = create_website_with_mode("stale-preview-publisher", "legacy")
    inventory = Distillator::TransitionRuntime.staging_rollout_inventory
    site.update!(operational_status: "inactive")
    Distillator::TransitionRuntime.stubs(:staging_rollout_inventory).returns(inventory)
    result = Distillator::StagingRolloutRepair.call(apply: true)
    assert_not result.success?
    assert_equal 0, result.repaired_count
    assert_equal "legacy", site.reload.distillator_mode
    assert_equal 0, site.rollout_events.count
  end

  test "apply refuses outside staging and changes nothing" do
    ENV["DISTILLATOR_RUNTIME"] = "production"
    legacy = create_website_with_mode("repair-production-legacy", "legacy")

    result = Distillator::StagingRolloutRepair.call(apply: true)

    assert_equal false, result.success?
    assert_equal false, result.applied
    assert_equal false, result.dry_run
    assert_equal 1, result.invalid_count
    assert_equal 0, result.repaired_count
    assert_includes result.errors, "Staging rollout repair can only run on staging."
    assert_equal [], result.changed_websites
    assert_equal [legacy.id], result.websites.map(&:id)
    assert_equal [legacy.id], result.unchanged_websites.map(&:id)
    assert_equal "legacy", legacy.reload.distillator_mode
    assert_equal 0, legacy.rollout_events.count
  end

  private

  def create_website_with_mode(seedurl, mode)
    Website.create!(
      name: "Repair #{seedurl}",
      seedurl: seedurl,
      graph_name: "https://#{seedurl}.example/graph",
      default_language: "en",
      distillator_mode: mode
    )
  end
end
