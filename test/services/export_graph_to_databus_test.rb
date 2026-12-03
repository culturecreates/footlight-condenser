require 'test_helper'

class ExportGraphToDatabusTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
  end
  teardown do
    clear_enqueued_jobs
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "check schedule" do
    BatchJobsController.any_instance.stubs(:refresh_upcoming_events_jobs)
    BatchJobsController.any_instance.stubs(:check_for_new_webpages_jobs)

    ExportGraphToDatabus.check_schedule('http://localhost:3000')
    assert Distillator::RefreshCycle.exists?(status: "ready")
    assert enqueued_jobs.all? { |job| job[:at].nil? }
  end

end
