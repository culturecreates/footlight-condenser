require "test_helper"

class ResourceListGroupTestJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Diagnostic job", seedurl: "diagnostic-job", default_language: "en", graph_name: "https://example.org/graph")
    @run = ResourceListTestRun.create!(website: @site, status: "queued")
  end

  teardown { ActiveJob::Base.queue_adapter = @previous_adapter }

  test "duplicate delivery executes the extraction once and never imports" do
    result = ResourceLists::GroupTest::Result.new(status: "passed", details: { import_authorized: false })
    ResourceLists::GroupTest.expects(:call).once.with(website: @site).returns(result)
    AddWebpagesJob.expects(:perform_later).never
    2.times { ResourceListGroupTestJob.perform_now(@run.id) }
    assert_equal "passed", @run.reload.status
    assert_equal false, @run.details.fetch("import_authorized")
  end

  test "renderer credentials are redacted from persisted failure evidence" do
    ResourceLists::GroupTest.expects(:call).raises(RuntimeError, "Failed https://phantomjscloud.com/api/browser/v2/fake-private-key/?request=example")
    ResourceListGroupTestJob.perform_now(@run.id)
    assert_equal "failed", @run.reload.status
    refute_includes @run.error_message, "fake-private-key"
    assert_includes @run.error_message, "%5BFILTERED%5D"
  end

  test "dynamic requests retain their pinned plan in the completed report" do
    config = { "123" => { "max_pages" => 2 } }
    @run.update!(details: { request: { dynamic_lists: config } })
    result = ResourceLists::GroupTest::Result.new(status: "passed", details: { import_authorized: false })
    ResourceLists::GroupTest.expects(:call).with(website: @site, dynamic_lists: config).returns(result)
    AddWebpagesJob.expects(:perform_later).never
    ResourceListGroupTestJob.perform_now(@run.id)
    assert_equal "passed", @run.reload.status
    assert_equal config, @run.details.dig("request", "dynamic_lists")
  end

  test "deletion of a QA site during execution does not recreate or update deleted evidence" do
    ResourceLists::GroupTest.expects(:call).with do |**_args|
      @site.destroy!
      true
    end.raises(RuntimeError, "Website deleted")
    ResourceListGroupTestJob.perform_now(@run.id)
    refute ResourceListTestRun.exists?(@run.id)
  end

  test "an interrupted guarded worker becomes retryable without replaying partial evidence" do
    @run.update!(status: "running", started_at: 1.minute.ago,
      details: { execution_guard: ResourceListTestRun::EXECUTION_GUARD })
    mode = @site.distillator_mode
    AddWebpagesJob.expects(:perform_later).never
    Distillator::TransitionBatchReconcileJob.perform_now
    assert_equal "failed", @run.reload.status
    assert_match(/worker stopped/, @run.error_message)
    assert_equal mode, @site.reload.distillator_mode
  end

  test "a live worker lock prevents recovery or duplicate delivery even when a timestamp is old" do
    @run.update!(status: "running", started_at: 1.day.ago,
      details: { execution_guard: ResourceListTestRun::EXECUTION_GUARD })
    connection = ResourceListTestRun.connection
    params = connection.raw_connection.conninfo_hash.transform_keys(&:to_s)
      .slice("host", "port", "user", "password", "dbname", "sslmode")
    other = PG.connect(params)
    key = "hashtextextended(#{connection.quote("resource_list_test_run:#{@run.id}")}, 0)"
    other.exec("SELECT pg_advisory_lock(#{key})")
    ResourceLists::GroupTest.expects(:call).never
    ResourceListTestRun.recover_interrupted!(website: @site)
    StrictPairingVerificationJob.expects(:perform_later).never
    ResourceListGroupTestJob.perform_now(@run.id)
    assert_equal "running", @run.reload.status
    other.close
    ResourceListTestRun.recover_interrupted!(website: @site)
    assert_equal "failed", @run.reload.status
  ensure
    other&.close unless other&.finished?
  end

  test "unguarded old executions are not falsely recovered and late completions cannot overwrite failure" do
    @run.update!(status: "running", started_at: 1.day.ago)
    ResourceListTestRun.recover_interrupted!(website: @site)
    assert_equal "running", @run.reload.status
    @run.update!(status: "queued")
    result = ResourceLists::GroupTest::Result.new(status: "passed", details: { import_authorized: false })
    ResourceLists::GroupTest.expects(:call).with do |**_args|
      @run.update!(status: "failed", error_message: "Stopped separately")
      true
    end.returns(result)
    ResourceListGroupTestJob.perform_now(@run.id)
    assert_equal "failed", @run.reload.status
    assert_equal "Stopped separately", @run.error_message
  end
end
