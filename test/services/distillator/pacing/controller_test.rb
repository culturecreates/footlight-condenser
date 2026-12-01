require "test_helper"

class Distillator::Pacing::ControllerTest < ActiveSupport::TestCase
  self.use_transactional_tests = false
  Controller = Distillator::Pacing::Controller
  Context = Distillator::Pacing::Context

  setup do
    @site = websites(:one)
    @old_mode = @site.fetch_pacing_mode
    @old_env = ENV.delete("DISTILLATOR_FETCH_PACING_MODE")
    @site.update!(fetch_pacing_mode: "enforce")
    @url = "https://adaptive-test.example/event"
  end
  teardown do
    @site.update!(fetch_pacing_mode: @old_mode)
    ENV["DISTILLATOR_FETCH_PACING_MODE"] = @old_env
    Distillator::FetchHostProfile.where(host: %w[adaptive-test.example other-test.example]).destroy_all
    Distillator::FetchPacingReceipt.where(active_job_id: @job&.job_id).delete_all if @job
    Distillator::FetchDeferredJob.where(active_job_id: @job&.job_id).delete_all if @job
  end

  test "admission is visible to other sessions and excludes simultaneous requests across websites" do
    first = in_site { Controller.admit(url: @url, method: "GET") }
    other = websites(:two)
    error = assert_raises(Distillator::Pacing::Deferred) do
      Context.with_website(other) { Controller.admit(url: @url, method: "GET") }
    end
    assert_equal "host_request_in_flight", error.reason
    assert_operator error.retry_at, :>, Time.current
    first.finish(url: @url, status: 200, body: "<html>Event</html>")
    assert_equal 1, profile.requests_count
    error = assert_raises(Distillator::Pacing::Deferred) { in_site { Controller.admit(url: @url, method: "GET") } }
    assert_equal "host_cooldown", error.reason
  ensure
    first&.release
  end

  test "network feedback survives caller transaction rollback and 403 remains held even with pacing disabled" do
    ActiveRecord::Base.transaction do
      ticket = in_site { Controller.admit(url: @url, method: "GET") }
      ticket.finish(url: @url, status: 403, body: "Denied")
      raise ActiveRecord::Rollback
    end
    assert_equal "forbidden", profile.suspension_reason
    @site.update!(fetch_pacing_mode: "off")
    error = assert_raises(Distillator::Pacing::Deferred) { in_site { Controller.admit(url: @url, method: "GET") } }
    assert_equal "forbidden", error.reason
  end

  test "host review cannot shorten a server cooldown" do
    ticket = in_site { Controller.admit(url: @url, method: "GET") }
    ticket.finish(url: @url, status: 429, body: "Slow", headers: { "Retry-After" => "7200" })
    cooldown = profile.cooldown_until
    profile.update!(suspended_at: Time.current, suspension_reason: "operator_review")
    profile.resume_after_review!
    assert_nil profile.suspended_at
    assert_equal cooldown, profile.cooldown_until
    error = assert_raises(Distillator::Pacing::Deferred) { in_site { Controller.admit(url: @url, method: "GET") } }
    assert_equal cooldown, error.retry_at
  end

  test "unconfirmed network attempt suspends rather than guessing that it is safe to retry" do
    ticket = in_site { Controller.admit(url: @url, method: "GET") }
    ticket.release
    error = assert_raises(Distillator::Pacing::Deferred) { in_site { Controller.admit(url: @url, method: "GET") } }
    assert_equal "unconfirmed_prior_request", error.reason
    profile.resume_after_review!
    assert_equal "reviewed", profile.attempts.first.status
  end

  test "opaque transport and non-idempotent requests are held before enforcement dispatch" do
    error = assert_raises(Distillator::Pacing::Deferred) { in_site { Controller.opaque!(@url) } }
    assert_equal "opaque_transport_requires_native_fetch", error.reason
    error = assert_raises(Distillator::Pacing::Deferred) { in_site { Controller.admit(url: @url, method: "POST") } }
    assert_equal "non_idempotent_transport_needs_review", error.reason
    assert_equal 0, profile.attempts.count
  end

  test "continuation receipts survive rollback with bytes and symbol keys intact" do
    @job = RefreshWebpageJob.new(42)
    Context.with_job(@job) do
      ActiveRecord::Base.transaction do
        Distillator::Pacing::Ledger.write(kind: "wire", position: 1, digest: "abc", payload: { bytes: "\xFF".b })
        raise ActiveRecord::Rollback
      end
      assert_equal({ bytes: "\xFF".b }, Distillator::Pacing::Ledger.read(kind: "wire", position: 1, digest: "abc"))
      error = assert_raises(Distillator::Pacing::Deferred) { Distillator::Pacing::Ledger.read(kind: "wire", position: 1, digest: "changed") }
      assert_equal "refresh_context_changed_or_expired", error.reason
    end
  end

  test "expired continuation is held instead of silently fetching its old prefix again" do
    @job = RefreshWebpageJob.new(42)
    Context.with_job(@job) do
      Distillator::Pacing::Ledger.write(kind: "wire", position: 1, digest: "abc", payload: { body: "old" })
      Distillator::FetchPacingReceipt.where(active_job_id: @job.job_id).update_all(created_at: 25.hours.ago)
      error = assert_raises(Distillator::Pacing::Deferred) { Distillator::Pacing::Ledger.read(kind: "wire", position: 1, digest: "abc") }
      assert_equal "refresh_context_changed_or_expired", error.reason
    end
  end

  private
  def in_site(&block) = Context.with_website(@site, &block)
  def profile = Distillator::FetchHostProfile.find_by!(host: "adaptive-test.example")
end
