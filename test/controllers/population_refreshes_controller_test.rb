require "test_helper"

class PopulationRefreshesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
    @good = Website.create!(name: "Population good", seedurl: "population-good", operational_status: "active")
    @blocked = Website.create!(name: "Population blocked", seedurl: "population-blocked", operational_status: "active")
    @inactive = Website.create!(name: "Population inactive", seedurl: "population-inactive", operational_status: "inactive")
    @qa = Website.create!(name: "Population QA", seedurl: "population-qa", test_copy_of_website_id: @good.id)
    @template = Website.create!(name: "Population Template", seedurl: "population-template")
    @old = @blocked.refresh_cycles.create!(root_url: "https://example.org", status: "blocked", error_message: "Old obligation")
    @ids = Distillator::PopulationRefresh.sites.map(&:id)
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "preview is read only; the exact population is confirmed without including inactive or QA" do
    assert_no_difference("Distillator::RefreshCycle.count") do
      assert_no_enqueued_jobs { get population_refresh_path(format: :json) }
    end
    assert_response :success
    observed = response.parsed_body.fetch("rows").pluck("website_id").sort
    assert_equal @ids.sort, observed
    assert_includes observed, @good.id
    assert_includes observed, @blocked.id
    assert_empty observed & [@inactive.id, @qa.id, @template.id]
    assert_equal @old.id, response.parsed_body.fetch("rows").find { |row| row["website_id"] == @blocked.id }["existing_cycle_id"]
  end

  test "a blocked Website cannot prevent another Website receiving independent refresh-only work" do
    marker = @good.last_refresh
    # Exercise real per-site admission for these two Websites independently
    # of any other fixtures left in the test database.
    Distillator::PopulationRefresh.stubs(:sites).returns([@blocked, @good])
    Distillator::RefreshCycle.any_instance.expects(:queue_roots!).once
    post population_refresh_path(format: :json), params: { confirm_refresh_only: "1", website_ids: [@blocked.id, @good.id] }
    assert_response :accepted
    result = response.parsed_body
    assert_equal({ "accepted" => 1, "existing_cycle" => 1 }, result.fetch("outcomes"))
    assert_equal false, result["publication_authorized"]
    cycle = @good.refresh_cycles.sole
    assert cycle.refresh_only?
    assert_not cycle.claim_export!
    assert_equal marker, @good.reload.last_refresh
    assert_equal ["blocked", "Old obligation"], @old.reload.attributes.values_at("status", "error_message")
    assert_equal 0, @inactive.refresh_cycles.count
    assert_equal 0, @qa.refresh_cycles.count
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "a stale preview or absent confirmation cannot dispatch any site" do
    Distillator::RefreshCycle.any_instance.expects(:queue_roots!).never
    assert_no_difference("Distillator::RefreshCycle.count") do
      post population_refresh_path(format: :json), params: { website_ids: @ids }
      assert_response :conflict
      @good.update!(operational_status: "inactive")
      post population_refresh_path(format: :json), params: { confirm_refresh_only: "1", website_ids: @ids }
      assert_response :conflict
    end
  end
end
