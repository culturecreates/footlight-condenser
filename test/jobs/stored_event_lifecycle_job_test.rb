# frozen_string_literal: true

require "test_helper"

class StoredEventLifecycleJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Delivery lifecycle", seedurl: "placedesarts-com")
    @run = EventLifecycle::StoredPageOperation.start!(website: @site, mode: "dry_run")
    Distillator::FetchService.expects(:fetch_result).never
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  test "reservation prevents duplicate enqueue and the actual job completes an empty stored population" do
    assert_enqueued_jobs 1, only: StoredEventLifecycleJob do
      assert EventLifecycle::Delivery.enqueue!(@run)
      assert EventLifecycle::Delivery.enqueue!(@run)
    end
    token = @run.reload.job_id
    assert token.present?
    perform_enqueued_jobs(only: StoredEventLifecycleJob)
    assert_equal "completed", @run.reload.status
    assert_equal 0, @run.cursor
    assert_equal 0, @run.decisions.count
    assert_nil @run.job_id
    assert_no_enqueued_jobs do
      refute EventLifecycle::Delivery.enqueue!(@run, resume: true)
    end
  end

  test "explicit resume never duplicates a reserved continuation" do
    assert_enqueued_jobs 1, only: StoredEventLifecycleJob do
      assert EventLifecycle::Delivery.enqueue!(@run)
    end
    reservation = @run.reload.job_id
    @run.update!(status: "waiting", next_batch_at: Time.current + 120.seconds)
    assert_no_enqueued_jobs do
      assert EventLifecycle::Delivery.enqueue!(@run, resume: true)
    end
    assert_equal reservation, @run.reload.job_id
    assert_equal "waiting", @run.status
    assert_enqueued_jobs 1, only: StoredEventLifecycleJob do
      assert EventLifecycle::Delivery.enqueue!(@run, resume: true, force: true)
    end
    refute_equal reservation, @run.reload.job_id
  end

  test "queue failure is visible and explicit resume recovers the same inputs" do
    original = @run.inputs.deep_dup
    StoredEventLifecycleJob.any_instance.stubs(:enqueue).raises(RuntimeError, "queue unavailable")
    refute EventLifecycle::Delivery.enqueue!(@run)
    assert_equal "enqueue_failed", @run.reload.status
    assert_nil @run.job_id
    assert_equal "RuntimeError", @run.error_code
    StoredEventLifecycleJob.any_instance.unstub(:enqueue)
    assert_enqueued_jobs 1, only: StoredEventLifecycleJob do
      assert EventLifecycle::Delivery.enqueue!(@run, resume: true)
    end
    assert_equal original, @run.reload.inputs
    perform_enqueued_jobs(only: StoredEventLifecycleJob)
    assert_equal "completed", @run.reload.status
  end

  test "an interrupted worker leaves a resumable operation without resetting its source or cursor" do
    EventLifecycle::StoredPageOperation.stubs(:advance!).raises(RuntimeError, "worker interrupted")
    assert_raises(RuntimeError) { StoredEventLifecycleJob.perform_now(@run.id, 1) }
    assert_equal "enqueue_failed", @run.reload.status
    assert_equal 0, @run.cursor
    assert_equal 0, @run.decisions.count
    EventLifecycle::StoredPageOperation.unstub(:advance!)
    StoredEventLifecycleJob.perform_now(@run.id, 1)
    assert_equal "completed", @run.reload.status
  end
end
