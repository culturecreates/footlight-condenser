# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class QaFetchPacerTest < ActiveSupport::TestCase
    def pacer(max_requests: 4)
      @time = 100.0
      @slept = []
      QaFetchPacer.new(min_interval: 3, jitter: 0, max_requests: max_requests,
        clock: -> { @time },
        sleeper: ->(seconds) { @slept << seconds; @time += seconds },
        random: -> { 0.0 })
    end

    test "spaces successive requests on same origin but not different origins" do
      limiter = pacer
      assert limiter.before_fetch!("https://venue.example/fr/index")
      assert_empty @slept
      assert limiter.before_fetch!("https://venue.example/en/index")
      assert_equal [3.0], @slept
      assert limiter.before_fetch!("https://other.example/index")
      assert_equal [3.0], @slept
      assert_equal 3, limiter.request_count
    end

    test "429 stops subsequent requests and preserves Retry-After without retry storms" do
      limiter = pacer
      limiter.before_fetch!("https://venue.example/index")
      assert_raises(QaFetchPacer::Stopped) do
        limiter.observe!(response: { status: :abort, http_code: 429, headers: { "Retry-After" => "120" } })
      end
      assert_equal "rate_limited", limiter.halt_reason
      assert_equal "120", limiter.retry_after
      assert_raises(QaFetchPacer::Stopped) { limiter.before_fetch!("https://venue.example/next") }
      assert_equal 1, limiter.request_count
    end

    test "403 and 503 Retry-After stop while ordinary 503 records a failed fetch" do
      limiter = pacer
      limiter.before_fetch!("https://venue.example/first")
      limiter.observe!(response: { status: :abort, http_code: 503, headers: {} })
      assert_equal 1, limiter.failed_fetches
      limiter.before_fetch!("https://venue.example/second")
      assert_raises(QaFetchPacer::Stopped) do
        limiter.observe!(response: { status: :abort, http_code: 403, headers: {} })
      end
      assert_equal "access_forbidden", limiter.halt_reason

      again = pacer
      again.before_fetch!("https://venue.example/index")
      assert_raises(QaFetchPacer::Stopped) do
        again.observe!(response: { status: :abort, http_code: 503, headers: { "retry-after" => "300" } })
      end
      assert_equal "server_retry_after", again.halt_reason
      assert_equal "300", again.retry_after
    end

    test "bounded request budget and safe HTTPS-only URLs" do
      limiter = pacer(max_requests: 1)
      assert_raises(ArgumentError) { limiter.before_fetch!("http://venue.example/index") }
      assert_equal 0, limiter.request_count
      limiter.before_fetch!("https://venue.example/index")
      assert_raises(QaFetchPacer::Stopped) { limiter.before_fetch!("https://venue.example/next") }
      assert_equal "request_budget_exhausted", limiter.halt_reason
      assert_equal 1, limiter.request_count
    end

    test "transient failure is not interpreted as a successful Event extraction" do
      limiter = pacer
      limiter.before_fetch!("https://venue.example/page")
      limiter.observe!(response: { status: :abort, http_code: 504, headers: {} })
      assert_equal 1, limiter.failed_fetches
      assert_nil limiter.halt_reason
      assert_equal 1, limiter.status.fetch("requests")
    end
  end
end
