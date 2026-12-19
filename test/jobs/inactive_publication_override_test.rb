require "test_helper"

class InactivePublicationOverrideTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @site.update!(operational_status: "inactive")
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @adapter
  end

  def request_override(**options)
    Distillator::RefreshCycle.request_publication!(website: @site, root_url: "https://condenser.example",
      override_inactive: true, actor: "authenticated operator", reason: "Approved one-time delivery", **options)
  end

  test "explicit inactive authorization is durable and only the claimed job can use it" do
    cycle = request_override
    assert_equal "inactive", @site.reload.operational_status
    assert_equal "authenticated operator", cycle.publication_authorization.fetch("actor")
    assert_equal "Approved one-time delivery", cycle.publication_authorization.fetch("reason")
    assert_enqueued_with(job: ExportToArtsdataJob, args: [@site.seedurl, cycle.root_url, cycle.id])
    job = ActiveJob::Base.deserialize(enqueued_jobs.find { |item| item[:job] == ExportToArtsdataJob })
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::PublicationPolicy.authorize_delivery!(@site, publication_cycle_id: cycle.id, publication_job_id: job.job_id)
    end
    ExportGraphToDatabus.expects(:export_events).once.with(@site.seedurl, cycle.root_url,
      refresh_cycle_id: cycle.id, publication_cycle_id: cycle.id, publication_job_id: job.job_id).returns(stub(code: "201"))
    job.perform_now
    job.perform_now
    assert_equal "exported", cycle.reload.status
    assert_equal job.job_id, cycle.publication_authorization.fetch("claimed_job_id")
    assert cycle.publication_authorization.fetch("claimed_at").present?
    assert_equal "inactive", @site.reload.operational_status
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::PublicationPolicy.authorize_delivery!(@site, publication_cycle_id: cycle.id, publication_job_id: job.job_id)
    end
  end

  test "both delivery boundaries require a matching claimed authorization and production environment" do
    cycle = request_override
    refute cycle.claim_export!(job_id: "unissued-job")
    authorized_job_id = cycle.publication_authorization.fetch("authorized_job_id")
    assert cycle.claim_export!(job_id: authorized_job_id)
    authorization = { publication_cycle_id: cycle.id, publication_job_id: authorized_job_id }
    assert_raises(Distillator::PublicationPolicy::Denied) { Distillator::PublicationPolicy.authorize_delivery!(@site) }
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::PublicationPolicy.authorize_delivery!(@site, **authorization.merge(publication_job_id: "other-job"))
    end
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::PublicationPolicy.authorize_delivery!(websites(:two), **authorization)
    end
    client = mock("S3 client")
    Aws::S3::Client.expects(:new).once.returns(client)
    client.expects(:put_object).once.returns(:saved)
    assert_equal :saved, ExportGraphToDatabus.save_on_s3(jsonld: "[]", artifact: @site.seedurl,
      version: "2026-12-14", file: "one.json", **authorization)
    HTTParty.expects(:post).once.returns(stub(code: "201"))
    args = { group: "footlight", artifact: @site.seedurl, version: "2026-12-14",
      download_url: "https://data.culturecreates.com/databus/culture-creates/footlight/one/2026-12-14/one.json",
      download_file: "one.json", report_callback_url: "https://condenser.example" }
    assert_equal "201", ExportGraphToDatabus.add_to_databus(**args, **authorization).code
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(false)
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.save_on_s3(jsonld: "[]", artifact: @site.seedurl, version: "2026-12-14", file: "one.json", **authorization)
    end
    assert_raises(Distillator::PublicationPolicy::Denied) { ExportGraphToDatabus.add_to_databus(**args, **authorization) }
  end

  test "ordinary inactive request, missing audit details, QA copy and nonproduction cannot authorize" do
    assert_no_difference("Distillator::RefreshCycle.count") do
      assert_raises(Distillator::PublicationPolicy::Denied) { request_override(override_inactive: false) }
      assert_raises(Distillator::PublicationPolicy::Denied) { request_override(actor: nil) }
      assert_raises(Distillator::PublicationPolicy::Denied) { request_override(reason: " ") }
      @site.update!(test_copy_of_website: websites(:two))
      assert_raises(Distillator::PublicationPolicy::Denied) { request_override }
      @site.update!(test_copy_of_website: nil)
      Distillator::PublicationPolicy.stubs(:production_environment?).returns(false)
      assert_raises(Distillator::PublicationPolicy::Denied) { request_override }
    end
    assert_no_enqueued_jobs
  end

  test "activity transition cancels unused override and preserves its audit receipt" do
    cycle = request_override
    before = cycle.publication_authorization
    @site.update!(operational_status: "active")
    @site.update!(operational_status: "inactive")
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
    assert_equal "cancelled", cycle.reload.status
    assert_equal before, cycle.publication_authorization
  end

  test "expired override cannot be revived and scheduler never enqueues it" do
    cycle = request_override
    clear_enqueued_jobs
    cycle.reconcile!
    assert_no_enqueued_jobs
    travel 25.hours do
      cycle.reconcile!
      assert_equal "cancelled", cycle.reload.status
      ExportGraphToDatabus.expects(:export_events).never
      ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
      assert_no_enqueued_jobs
    end
  end

  test "failed override delivery remains consumed and is not automatically retried" do
    cycle = request_override
    job = ActiveJob::Base.deserialize(enqueued_jobs.find { |item| item[:job] == ExportToArtsdataJob })
    ExportGraphToDatabus.expects(:export_events).once.raises(RuntimeError, "delivery outcome unknown")
    assert_raises(RuntimeError) { job.perform_now }
    assert_equal "failed", cycle.reload.status
    assert_equal job.job_id, cycle.publication_authorization.fetch("claimed_job_id")
    job.perform_now
    assert_raises(Distillator::PublicationPolicy::Denied) { request_override }
  end
end
