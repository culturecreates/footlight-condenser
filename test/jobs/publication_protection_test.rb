require "test_helper"

class PublicationProtectionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @site.update!(operational_status: "active")
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @adapter
  end

  def ready_cycle
    Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "ready", queue_completed_at: Time.current)
  end

  test "non-production rejects both low-level delivery boundaries and scheduled delivery" do
    Aws::S3::Client.expects(:new).never
    HTTParty.expects(:post).never
    JsonldGenerator.expects(:dump_events).never
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.save_on_s3(jsonld: "[]", artifact: @site.seedurl, version: "2026-12-14", file: "one.json")
    end
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.add_to_databus(group: "footlight", artifact: @site.seedurl, version: "2026-12-14",
        download_url: "https://data.culturecreates.com/databus/culture-creates/footlight/one/2026-12-14/one.json",
        download_file: "one.json", report_callback_url: "https://condenser.example")
    end
    cycle = ready_cycle
    assert_no_difference("Distillator::Publication.count") do
      ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
    end
    assert_equal "completed_without_publication", cycle.reload.status
    assert_match(/outside Production/, cycle.error_message)
    assert cycle.completed_at
    cycle.reconcile!
    assert_no_enqueued_jobs
  end

  test "recognized staging denies publication even with Rails production mode" do
    Rails.env.stubs(:production?).returns(true)
    Distillator::TransitionRuntime.stubs(:staging?).returns(true)
    refute Distillator::PublicationPolicy.production_environment?
    Aws::S3::Client.expects(:new).never
    HTTParty.expects(:post).never
    JsonldGenerator.expects(:dump_events).never
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.save_on_s3(jsonld: "[]", artifact: @site.seedurl, version: "2026-12-14", file: "one.json")
    end
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.add_to_databus(group: "footlight", artifact: @site.seedurl, version: "2026-12-14",
        download_url: "https://data.culturecreates.com/databus/culture-creates/footlight/one/2026-12-14/one.json",
        download_file: "one.json", report_callback_url: "https://condenser.example")
    end
    cycle = ready_cycle
    assert_no_difference("Distillator::Publication.count") do
      ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
    end
    assert_equal "completed_without_publication", cycle.reload.status
    @site.update!(operational_status: "inactive")
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::RefreshCycle.request_publication!(website: @site, root_url: cycle.root_url,
        override_inactive: true, actor: "test", reason: "No staging override")
    end
  end

  test "production environment remains allowed when not a staging runtime" do
    Rails.env.stubs(:production?).returns(true)
    Distillator::TransitionRuntime.stubs(:staging?).returns(false)
    assert Distillator::PublicationPolicy.production_environment?
  end

  test "inactive QA and unknown Websites cannot be authorized even in Production" do
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    Aws::S3::Client.expects(:new).never
    HTTParty.expects(:post).never
    @site.update!(operational_status: "inactive")
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.save_on_s3(jsonld: "[]", artifact: @site.seedurl, version: "2026-12-14", file: "one.json")
    end
    assert_raises(Distillator::PublicationPolicy::Denied) { Distillator::PublicationPolicy.authorize!(nil) }
    @site.update!(operational_status: "active", test_copy_of_website: websites(:two))
    assert_raises(Distillator::PublicationPolicy::Denied) { Distillator::PublicationPolicy.authorize!(@site) }
  end

  test "an active artifact cannot authorize submission of another artifact" do
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    HTTParty.expects(:post).never
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.add_to_databus(group: "footlight", artifact: @site.seedurl, version: "2026-12-14",
        download_url: "https://data.culturecreates.com/databus/culture-creates/footlight/other/2026-12-14/other.json",
        download_file: "other.json", report_callback_url: "https://condenser.example")
    end
  end

  test "authorized active production artifact can reach both delivery boundaries" do
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    client = mock("S3 client")
    Aws::S3::Client.expects(:new).once.returns(client)
    client.expects(:put_object).once.with(has_entries(bucket: "data.culturecreates.com",
      key: "databus/culture-creates/footlight/one/2026-12-14/one.json", body: "[]", if_none_match: "*")).returns(:saved)
    assert_equal :saved, ExportGraphToDatabus.save_on_s3(jsonld: "[]", artifact: @site.seedurl,
      version: "2026-12-14", file: "one.json")
    url = "https://data.culturecreates.com/databus/culture-creates/footlight/one/2026-12-14/one.json"
    HTTParty.expects(:post).once.with(anything, has_entries(query: has_entries(artifact: "one", downloadUrl: url))).returns(stub(code: "201"))
    result = ExportGraphToDatabus.add_to_databus(group: "footlight", artifact: @site.seedurl,
      version: "2026-12-14", download_url: url, download_file: "one.json", report_callback_url: "https://condenser.example")
    assert_equal "201", result.code
  end

  test "authorized active manual publication creates a single identified cycle" do
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    cycle = Distillator::RefreshCycle.request_publication!(website: @site, root_url: "https://condenser.example")
    assert_equal "ready", cycle.status
    assert_enqueued_with(job: ExportToArtsdataJob, args: [@site.seedurl, cycle.root_url, cycle.id])
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::RefreshCycle.request_publication!(website: @site, root_url: cycle.root_url)
    end
    ExportGraphToDatabus.expects(:export_events).once.with(@site.seedurl, cycle.root_url, refresh_cycle_id: cycle.id).returns(stub(code: "201"))
    2.times { ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id) }
    assert_equal "exported", cycle.reload.status
  end

  test "legacy unscoped jobs cannot deliver or release another cycle" do
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    cycle = ready_cycle
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url)
    assert_equal "ready", cycle.reload.status
    assert_no_enqueued_jobs
  end

  test "non-production manual request creates no cycle" do
    assert_no_difference("Distillator::RefreshCycle.count") do
      assert_raises(Distillator::PublicationPolicy::Denied) do
        Distillator::RefreshCycle.request_publication!(website: @site, root_url: "https://condenser.example")
      end
    end
    assert_no_enqueued_jobs
  end
end
