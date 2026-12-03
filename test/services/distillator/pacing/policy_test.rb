require "test_helper"

class Distillator::Pacing::PolicyTest < ActiveSupport::TestCase
  Policy = Distillator::Pacing::Policy
  setup do
    @now = Time.utc(2026, 11, 30, 12)
    @profile = { "delay_ms" => 5000, "min_delay_ms" => 1000, "max_delay_ms" => 60000,
      "requests_count" => 0, "success_streak" => 0, "failure_streak" => 0 }
  end

  test "sustained exact healthy attempts cautiously increase rate and respect operator floors" do
    19.times { @profile = update("healthy") }
    assert_equal 5000, @profile["delay_ms"]
    @profile = update("healthy")
    assert_operator @profile["delay_ms"], :<, 5000
    assert_operator @profile["delay_ms"], :>, 4500
    @profile["min_delay_ms"] = 5000
    @profile = update("healthy")
    assert_equal 5000, @profile["delay_ms"]
  end

  test "unknown transport retry count cannot teach successful acceleration" do
    100.times { @profile = update("healthy", exact_attempt: false) }
    assert_equal 5000, @profile["delay_ms"]
    assert_equal 0, @profile["success_streak"]
  end

  test "429 slows immediately and never caps a valid server cooldown" do
    result = update("throttled", headers: { "Retry-After" => ["7200"] }, status: 429)
    assert_equal 10000, result["delay_ms"]
    assert_equal @now + 7200, result["cooldown_until"]
    assert_equal @now, result["last_throttled_at"]
    result = update("unavailable", headers: { "retry-after" => (@now + 1.day).httpdate }, status: 503)
    assert_equal @now + 1.day, result["cooldown_until"]
  end

  test "extreme Retry-After requires review rather than a shortened automatic retry" do
    result = update("throttled", headers: { "Retry-After" => (31.days.to_i).to_s })
    assert_equal "long_retry_after", result["suspension_reason"]
    assert_equal @now + 31.days, result["cooldown_until"]
  end

  test "late success cannot clear restriction or cooldown" do
    @profile.merge!("suspended_at" => @now, "cooldown_until" => @now + 1.hour, "success_streak" => 19)
    result = update("healthy")
    assert_equal @now, result["suspended_at"]
    assert_equal @now + 1.hour, result["cooldown_until"]
    assert_equal 5000, result["delay_ms"]
  end

  test "timeout backoff is bounded while server deadlines are not" do
    @profile["failure_streak"] = 30
    result = update("timeout")
    assert_equal @now + 3600, result["cooldown_until"]
    assert_nil result["suspended_at"]
  end

  test "HTTP and content signals distinguish restrictions from an extraction problem" do
    assert_equal "forbidden", classify(403, "Denied")
    assert_equal "throttled", classify(429, "Slow down")
    assert_equal "unavailable", classify(503, "Unavailable")
    assert_equal "neutral", classify(404, "Not found")
    assert_equal "neutral", classify(204, "")
    assert_equal "neutral", classify(200, "", method: "HEAD")
    assert_equal "healthy", classify(200, "<html><title>Concert</title><p>No dates yet</p></html>")
    assert_equal "content_issue", classify(200, "bad json", headers: { "content-type" => "application/json" })
    assert_equal "content_issue", classify(200, "")
    assert_equal "challenge", classify(200, "", headers: { "CF-Mitigated" => "challenge" })
    result = update("content_issue")
    assert_nil result["suspended_at"]
    assert_operator result["cooldown_until"], :>, @now
  end

  test "invalid Retry-After falls back conservatively" do
    assert_nil Policy.retry_deadline({ "Retry-After" => "nope" }, now: @now)
    assert_equal @now, Policy.retry_deadline({ "Retry-After" => (@now - 1.day).httpdate }, now: @now)
  end

  private
  def update(outcome, **options)
    Policy.update(@profile, outcome: outcome, duration_ms: 100, status: 200, headers: {}, now: @now, **options)
  end
  def classify(status, body, **options)
    Policy.classify(status: status, body: body, headers: {}, url: "https://example.test/event", **options)
  end
end
