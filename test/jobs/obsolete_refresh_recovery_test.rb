require "test_helper"

class ObsoleteRefreshRecoveryTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "running", queue_completed_at: Time.current)
    @job = RefreshWebpageJob.new(webpages(:one).id, "resource_list")
    @job.refresh_cycle_id = @cycle.id
    @job.enqueue
    @cycle.update!(status: "blocked", error_message: "Historical extraction incident")
    @task = @cycle.tasks.sole
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  def retire(**extra)
    @cycle.retire_without_publication!(actor: "local QA operator", reason: "Superseded by explicit refresh-only baseline",
      expected_updated_at: @cycle.reload.updated_at.iso8601(6), **extra)
  end

  test "retirement preserves errors, payloads and successful evidence without retrying or publishing" do
    @task.update!(status: "failed", error_message: "Original selected-source error")
    payload = @task.job_payload
    deferred = Distillator::FetchDeferredJob.record!(@job,
      Distillator::Pacing::Deferred.new(reason: "host_cooldown", retry_at: 1.minute.from_now))
    retire
    assert_equal "cancelled", @cycle.reload.status
    receipt = JSON.parse(@cycle.error_message)
    assert_equal "blocked", receipt.fetch("previous_status")
    assert_equal "Historical extraction incident", receipt.fetch("previous_error_message")
    assert_equal "local QA operator", receipt.fetch("actor")
    assert_equal "cancelled", @task.reload.status
    assert_equal "Original selected-source error", @task.error_message
    assert_equal payload, @task.job_payload
    assert_equal "cancelled", deferred.reload.status
    assert_nil deferred.retry_at
    assert_no_enqueued_jobs
  end

  test "queued retries and ResourceList descendants cannot revive retired work" do
    retire
    Distillator::RefreshRunner.expects(:call).never
    @job.perform_now
    @task.finish!("succeeded")
    @cycle.reconcile!
    assert_raises(ArgumentError) { @cycle.queue_roots! }
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, @cycle.root_url, @cycle.id)
    assert_equal "cancelled", @cycle.reload.status
    assert_equal "cancelled", @task.reload.status
    assert_raises(ArgumentError) { @task.retry_after_review! }
    assert_no_enqueued_jobs
  end

  test "a later cycle cannot change the retired cycle export identity" do
    retire
    old_id = @cycle.id
    fresh = Distillator::RefreshCycle.create!(website: @site, root_url: @cycle.root_url,
      status: "running", queue_completed_at: Time.current)
    fresh.reconcile!
    assert_enqueued_with(job: ExportToArtsdataJob, args: [@site.seedurl, fresh.root_url, fresh.id])
    refute enqueued_jobs.any? { |j| j[:job] == ExportToArtsdataJob && j[:args][2] == old_id }
    assert_equal "cancelled", @cycle.reload.status
  end

  test "stale inspection token and missing reason change nothing" do
    before = @cycle.attributes
    assert_raises(ArgumentError) { retire(expected_updated_at: 1.day.ago.iso8601(6)) }
    assert_equal before, @cycle.reload.attributes
    assert_raises(ArgumentError) { retire(reason: "") }
    assert_equal before, @cycle.reload.attributes
    assert_equal "queued", @task.reload.status
  end

  test "running or already exported cycles cannot be retired" do
    %w[running exporting exported].each do |state|
      @cycle.update!(status: state)
      assert_raises(ArgumentError) { retire }
      assert_equal state, @cycle.reload.status
    end
  end

  test "a held execution lease refuses retirement before any state changes" do
    key = "hashtextextended(#{Distillator::RefreshTask.connection.quote("distillator.refresh_task:#{@task.id}")}, 0)"
    Distillator::RefreshTask.connection_pool.with_connection do |connection|
      # PostgreSQL locks are reentrant per connection, so use a separate session.
      other = PG.connect(ActiveRecord::Base.connection_db_config.configuration_hash.slice(:host, :port, :database, :username)
        .transform_keys { |name| name == :username ? :user : name }.transform_keys { |name| name == :database ? :dbname : name })
      begin
        other.exec("SELECT pg_advisory_lock(#{key})")
        before = @cycle.attributes
        assert_raises(ArgumentError) { retire }
        assert_equal before, @cycle.reload.attributes
        assert_equal "queued", @task.reload.status
      ensure
        other.close
      end
    end
  end
end
