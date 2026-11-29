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

  test "deletion of a QA site during execution does not recreate or update deleted evidence" do
    ResourceLists::GroupTest.expects(:call).with do |**_args|
      @site.destroy!
      true
    end.raises(RuntimeError, "Website deleted")
    ResourceListGroupTestJob.perform_now(@run.id)
    refute ResourceListTestRun.exists?(@run.id)
  end
end
