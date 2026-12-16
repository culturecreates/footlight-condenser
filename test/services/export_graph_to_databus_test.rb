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

    # Fixture times are relative to fixture loading, not this test's clock.
    # Across UTC midnight a time from five minutes ago can sort after now.
    travel_to Time.utc(2026, 12, 15, 12, 0) do
      due = websites(:distillator_fixture_pack)
      other_due = websites(:culture3r_refresh_fixture)
      future = websites(:four)
      [due, other_due].each do |site|
        site.update_columns(last_refresh: 2.days.ago, schedule_time: Time.current - 5.minutes, schedule_every_days: 1)
      end
      future.update_columns(last_refresh: 2.days.ago, schedule_time: Time.current + 10.minutes, schedule_every_days: 1)

      ExportGraphToDatabus.check_schedule('http://localhost:3000')
      assert Distillator::RefreshCycle.exists?(website: due, status: "ready")
      assert Distillator::RefreshCycle.exists?(website: other_due, status: "ready")
      refute Distillator::RefreshCycle.exists?(website: future)
      assert enqueued_jobs.all? { |job| job[:at].nil? }
    end
  end

end
