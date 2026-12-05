require "test_helper"

class Distillator::FetchPacingControllerTest < ActionDispatch::IntegrationTest
  test "synchronous diagnostics return a retryable response instead of sleeping when admission is deferred" do
    Distillator::FetchPacingController.any_instance.stubs(:index).raises(
      Distillator::Pacing::Deferred.new(reason: "host_cooldown", retry_at: 30.seconds.from_now))
    get "/distillator/fetch_pacing.json"
    assert_response :service_unavailable
    assert_equal "fetch_deferred", response.parsed_body["error"]
    assert_equal "host_cooldown", response.parsed_body["reason"]
    assert_operator response.headers["Retry-After"].to_i, :>=, 29
  end
  test "monitoring displays outcomes and completion without making requests or exposing job arguments" do
    profile = Distillator::FetchHostProfile.create!(host: "operator.example", last_outcome: "throttled", last_status: 429,
      cooldown_until: 1.hour.from_now, suspended_at: Time.current, suspension_reason: "forbidden")
    profile.sites.create!(website: websites(:one), requests_count: 5, last_outcome: "healthy")
    Distillator::FetchDeferredJob.create!(active_job_id: "secret-job", job_class: "RefreshWebpageJob", status: "suspended", reason: "forbidden",
      job_payload: { "credentials" => "never-display-this-secret" })
    cycle = Distillator::RefreshCycle.create!(website: websites(:one), root_url: "https://condenser.example", status: "running", queue_completed_at: Time.current)
    cycle.tasks.create!(active_job_id: "task", job_class: "RefreshWebpageJob", status: "deferred")
    Distillator::FetchService.expects(:fetch_result).never
    get "/distillator/fetch_pacing"
    assert_response :success
    assert_select "h1", "Source fetch pacing"
    assert_includes response.body, "operator.example"
    assert_includes response.body, "throttled"
    assert_includes response.body, "Resume after investigation"
    assert_includes response.body, "Refresh and publishing"
    refute_includes response.body, "never-display-this-secret"
  end

  test "host override cannot replace server restriction fields through parameters" do
    profile = Distillator::FetchHostProfile.create!(host: "operator.example", suspended_at: Time.current, suspension_reason: "forbidden", cooldown_until: 1.hour.from_now)
    previous_deadline = profile.cooldown_until
    patch "/distillator/fetch_pacing/#{profile.id}", params: { profile: { mode: "observe", min_delay_ms: 3000,
      cooldown_until: nil, suspended_at: nil, delay_ms: 1 } }
    assert_redirected_to "/distillator/fetch_pacing"
    assert_equal 3000, profile.reload.min_delay_ms
    assert_equal 5000, profile.delay_ms
    assert_equal previous_deadline, profile.cooldown_until
    assert_equal "forbidden", profile.suspension_reason
  end

  test "invalid host overrides are rejected" do
    profile = Distillator::FetchHostProfile.create!(host: "operator.example")
    patch "/distillator/fetch_pacing/#{profile.id}", params: { profile: { mode: "enforce", min_delay_ms: 0 } }
    assert_redirected_to "/distillator/fetch_pacing"
    assert_equal 1000, profile.reload.min_delay_ms
  end

  test "website settings persist opt-in pacing and a stricter minimum" do
    site = websites(:one)
    patch website_path(site), params: { website: { fetch_pacing_mode: "observe", fetch_pacing_min_delay_ms: 7000 } }
    assert_redirected_to website_path(site)
    assert_equal "observe", site.reload.fetch_pacing_mode
    assert_equal 7000, site.fetch_pacing_min_delay_ms
  end
end
