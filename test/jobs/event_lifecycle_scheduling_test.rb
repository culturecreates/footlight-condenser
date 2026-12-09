# frozen_string_literal: true

require "test_helper"

class EventLifecycleSchedulingTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Scheduled history", seedurl: "placedesarts-com", exclude_past_events: true)
    property = Property.create!(label: "Dates", uri: "urn:schedule:dates", rdfs_class: RdfsClass.find_or_create_by!(name: "Event"))
    @site.sources.create!(property: property, selected: true, language: "", algorithm_value: "xpath=//time/@datetime")
    @cycle = @site.refresh_cycles.create!(root_url: "https://example.org", status: "building")
    Distillator::FetchService.expects(:fetch_result).never
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  test "scheduled stored-page maintenance is a tracked export prerequisite even without ResourceLists" do
    assert_enqueued_with(job: StoredEventLifecycleJob) { @cycle.queue_roots! }
    run = @site.event_lifecycle_runs.sole
    assert_equal @cycle.id, run.inputs["refresh_cycle_id"]
    assert_equal 1, @cycle.tasks.count
    refute @cycle.reload.claim_export!
    assert_enqueued_with(job: ExportToArtsdataJob) do
      perform_enqueued_jobs(only: StoredEventLifecycleJob)
    end
    assert_equal "completed", run.reload.status
    assert_equal ["succeeded"], @cycle.tasks.pluck(:status)
    assert @cycle.reload.claim_export!
  end

  test "failed publication of the reserved queue job cannot permit export and resume reuses its tracked task" do
    StoredEventLifecycleJob.any_instance.stubs(:enqueue).raises(RuntimeError, "queue lost")
    assert_raises(Distillator::RefreshCycle::RefreshFailed) { @cycle.queue_roots! }
    run = @site.event_lifecycle_runs.sole
    assert_equal "enqueue_failed", run.status
    assert_equal "blocked", @cycle.reload.status
    assert_equal 1, @cycle.tasks.count
    refute @cycle.claim_export!
    old_task = @cycle.tasks.sole
    StoredEventLifecycleJob.any_instance.unstub(:enqueue)
    assert EventLifecycle::Delivery.enqueue!(run, resume: true)
    assert_equal 1, @cycle.tasks.count
    assert_equal old_task.active_job_id, run.reload.job_id
    perform_enqueued_jobs(only: StoredEventLifecycleJob)
    assert_equal "completed", run.reload.status
    # Root queuing had not completed before failure; retry may reuse the
    # completed maintenance but must still queue/close the remaining roots.
    @cycle.queue_roots!
    assert_equal "ready", @cycle.reload.status
  end

  test "every delayed maintenance batch is tracked and export waits for the final one" do
    policy = EventLifecycle::Policy.for(@site)
    tiny = EventLifecycle::Policy.new(seedurl: policy.seedurl, profile: policy.profile, inherited: false,
      markers: policy.markers, configuration: policy.configuration.merge("batch_size" => 1))
    EventLifecycle::Policy.stubs(:for).returns(tiny)
    2.times do |n|
      @site.webpages.create!(url: "https://example.org/maintenance/#{n}", language: "en", rdf_uri: "urn:maintenance:#{n}",
        rdfs_class: RdfsClass.find_by!(name: "Event"), archive_date: 1.day.ago)
    end
    Distillator::CachedDocumentResolver.stubs(:call).returns(nil)
    @cycle.queue_roots!
    perform_enqueued_jobs(only: StoredEventLifecycleJob, at: Time.current)
    run = @site.event_lifecycle_runs.sole
    assert_equal "waiting", run.status
    assert_equal 1, run.cursor
    assert_equal %w[queued succeeded], @cycle.tasks.pluck(:status).sort
    assert_equal "running", @cycle.reload.status
    refute @cycle.claim_export!
    travel_to(run.next_batch_at + 1.second) do
      perform_enqueued_jobs(only: StoredEventLifecycleJob, at: Time.current)
    end
    assert_equal "completed", run.reload.status
    assert_equal 2, run.cursor
    assert_equal ["succeeded"], @cycle.tasks.distinct.pluck(:status)
    assert_equal "ready", @cycle.reload.status
  end

  test "changed extraction configuration blocks the tracked cycle instead of reporting maintenance success" do
    @cycle.queue_roots!
    @site.sources.first.update!(algorithm_value: "xpath=//changed-dates")
    assert_raises(Distillator::RefreshCycle::RefreshFailed) { perform_enqueued_jobs(only: StoredEventLifecycleJob) }
    assert_equal "stale", @site.event_lifecycle_runs.sole.status
    assert_equal "blocked", @cycle.reload.status
    assert_equal ["failed"], @cycle.tasks.pluck(:status)
    refute @cycle.claim_export!
  end

  test "a committed batch with failed child enqueue remains recoverable without losing the export gate" do
    policy = EventLifecycle::Policy.for(@site)
    tiny = EventLifecycle::Policy.new(seedurl: policy.seedurl, profile: policy.profile, inherited: false,
      markers: policy.markers, configuration: policy.configuration.merge("batch_size" => 1))
    EventLifecycle::Policy.stubs(:for).returns(tiny)
    2.times do |n|
      @site.webpages.create!(url: "https://example.org/queue-loss/#{n}", language: "en", rdf_uri: "urn:queue-loss:#{n}",
        rdfs_class: RdfsClass.find_by!(name: "Event"), archive_date: 1.day.ago)
    end
    Distillator::CachedDocumentResolver.stubs(:call).returns(nil)
    @cycle.queue_roots!
    StoredEventLifecycleJob.any_instance.stubs(:enqueue).raises(RuntimeError, "child queue unavailable")
    perform_enqueued_jobs(only: StoredEventLifecycleJob, at: Time.current)
    run = @site.event_lifecycle_runs.sole
    assert_equal "enqueue_failed", run.status
    assert_equal 1, run.cursor
    assert_equal %w[queued succeeded], @cycle.tasks.pluck(:status).sort
    refute @cycle.reload.claim_export!
    StoredEventLifecycleJob.any_instance.unstub(:enqueue)
    assert EventLifecycle::Delivery.enqueue!(run, resume: true)
    assert_equal 2, @cycle.tasks.count
    travel_to(run.next_batch_at + 1.second) do
      perform_enqueued_jobs(only: StoredEventLifecycleJob, at: Time.current)
    end
    assert_equal "completed", run.reload.status
    assert_equal "ready", @cycle.reload.status
    assert_equal ["succeeded"], @cycle.tasks.distinct.pluck(:status)
  end
end
