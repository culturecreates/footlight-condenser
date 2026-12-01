require "test_helper"

class Distillator::Pacing::TransportTest < ActiveSupport::TestCase
  include WebMock::API
  self.use_transactional_tests = false
  Context = Distillator::Pacing::Context

  setup do
    @site = websites(:one)
    @old_mode = @site.fetch_pacing_mode
    @site.update!(fetch_pacing_mode: "enforce")
    @url = "https://pacing-wire.example/start"
    @job = RefreshWebpageJob.new(42, { "force_scrape" => true })
    Resolv.stubs(:getaddresses).returns(["93.184.216.34"])
    WebMock.reset!
  end
  teardown do
    @site.update!(fetch_pacing_mode: @old_mode)
    Distillator::FetchHostProfile.where(host: %w[pacing-wire.example pacing-other.example]).destroy_all
    Distillator::FetchPacingReceipt.where(active_job_id: @job.job_id).delete_all
    Distillator::FetchCache.where("normalized_url LIKE ?", "https://pacing-%").delete_all
    WebMock.reset!
  end

  test "same host redirect resumes at the deferred hop without refetching the prefix" do
    origin = stub_request(:get, @url).to_return(status: 302, headers: { "Location" => "/final" }, body: "Moved")
    destination = stub_request(:get, "https://pacing-wire.example/final").to_return(status: 200, body: "<html><title>Concert</title></html>", headers: { "Content-Type" => "text/html" })
    first = assert_raises(Distillator::Pacing::Deferred) { in_job { fetch } }
    assert_equal "host_cooldown", first.reason
    assert_requested origin, times: 1
    assert_not_requested destination
    allow_next
    result = in_job { fetch }
    assert_equal :ok, result[:status]
    assert_equal "https://pacing-wire.example/final", result[:final_url]
    assert_requested origin, times: 1
    assert_requested destination, times: 1
    assert_equal 2, profile.requests_count
  end

  test "every cross host redirect has its own admission and observation" do
    stub_request(:get, @url).to_return(status: 301, headers: { "Location" => "https://pacing-other.example/event" })
    stub_request(:get, "https://pacing-other.example/event").to_return(status: 200, body: "<html>Event</html>")
    assert_equal :ok, in_job { fetch }[:status]
    assert_equal 1, profile.requests_count
    assert_equal 1, Distillator::FetchHostProfile.find_by!(host: "pacing-other.example").requests_count
  end

  test "redirect Retry-After also delays a cross-host destination without refetching the redirect" do
    origin = stub_request(:get, @url).to_return(status: 302, headers: { "Location" => "https://pacing-other.example/event", "Retry-After" => "120" })
    destination = stub_request(:get, "https://pacing-other.example/event").to_return(status: 200, body: "<html>Event</html>")
    error = assert_raises(Distillator::Pacing::Deferred) { in_job { fetch } }
    assert_equal "redirect_cooldown", error.reason
    assert_operator error.retry_at, :>, 119.seconds.from_now
    assert_not_requested destination
    early = assert_raises(Distillator::Pacing::Deferred) { in_job { fetch } }
    assert_equal "redirect_cooldown", early.reason
    assert_not_requested destination
    allow_next
    Distillator::Pacing::Store.stubs(:now).returns(121.seconds.from_now)
    assert_equal :ok, in_job { fetch }[:status]
    assert_requested origin, times: 1
    assert_requested destination, times: 1
  end

  test "fresh cache hits neither reserve slots nor produce healthy observations" do
    request = stub_request(:get, @url).to_return(status: 200, body: "<html>Event</html>")
    first = cached_fetch
    assert first.content_success?
    count = profile.requests_count
    second = cached_fetch
    assert second.cache_hit
    assert_equal count, profile.requests_count
    assert_requested request, times: 1
  end

  test "actual 429 preserves last good cache and defers until Retry-After before a forced retry" do
    stub_request(:get, @url).to_return(status: 200, body: "<html>Last good</html>")
    cached_fetch
    allow_next
    WebMock.reset!
    rate_limit = stub_request(:get, @url).to_return(status: 429, body: "Rate limited", headers: { "Retry-After" => "120" })
    result, error = in_job do
      value = cached_fetch(force_scrape: true)
      [value, Context.current.deferral]
    end
    assert_equal 429, result.http_response_code
    assert_equal "<html>Last good</html>", Distillator::FetchCache.find_by!(normalized_url: @url).html
    assert_equal "throttled", error.reason
    assert_operator error.retry_at, :>=, 119.seconds.from_now
    assert_requested rate_limit, times: 1
    assert_raises(Distillator::Pacing::Deferred) { in_job { fetch } }
    allow_next
    @job.pacing_retry_keys = [error.request_key]
    WebMock.reset!
    retry_request = stub_request(:get, @url).to_return(status: 200, body: "<html>Recovered</html>")
    recovered = in_job { cached_fetch }
    assert recovered.content_success?
    assert_equal "<html>Recovered</html>", recovered.html
    assert_requested retry_request, times: 1
  end

  test "network timeout records one adverse outcome and no synthetic successful attempt" do
    request = stub_request(:get, @url).to_timeout
    result, error = in_job { [fetch, Context.current.deferral] }
    assert_equal :abort, result[:status]
    assert_equal "timeout", error.reason
    assert_equal 1, profile.requests_count
    assert_equal "timeout", profile.last_outcome
    assert_requested request, times: 1
  end

  test "background probes outside DSL continuation scope always use actual transport and never replay qualification evidence" do
    request = stub_request(:get, @url).to_return(status: 200, body: "<html>Event</html>")
    2.times do |index|
      allow_next if index.positive?
      Context.with_website(@site) { Context.with_job(@job) { fetch } }
    end
    assert_requested request, times: 2
    assert_equal 2, profile.requests_count
    assert_equal 0, Distillator::FetchPacingReceipt.where(active_job_id: @job.job_id).count
  end

  test "observation overload does not defer source fetching while enforced hosts fail closed" do
    @site.update!(fetch_pacing_mode: "observe")
    request = stub_request(:get, @url).to_return(status: 200, body: "<html>Event</html>")
    Distillator::Pacing::Store.stubs(:checkout).raises(Distillator::Pacing::Deferred.new(reason: "pacing_controller_busy", retry_at: 5.seconds.from_now))
    assert_equal :ok, Context.with_website(@site) { fetch }[:status]
    assert_requested request, times: 1
    @site.update!(fetch_pacing_mode: "enforce")
    assert_raises(Distillator::Pacing::Deferred) { Context.with_website(@site) { fetch } }
    assert_requested request, times: 1
  end

  test "Wringer compatibility DSL cannot bypass enforcement through its direct client" do
    runner = Dsl::Core::AlgorithmRunner.new(url: @url, render_js: false, scrape_options: { website_id: @site.id, wringer_compatibility: true }, tracer: Dsl::Tracing::NullTracer.new)
    error = assert_raises(Distillator::Pacing::Deferred) { Context.with_job(@job) { runner.run('xpath=//h1') } }
    assert_equal "opaque_transport_requires_native_fetch", error.reason
    assert_equal 0, profile.requests_count
  end

  test "wire continuation retains compressed response bytes without a second network observation" do
    output = StringIO.new
    writer = Zlib::GzipWriter.new(output)
    writer.write("<html><h1>Concert</h1></html>")
    writer.close
    request = stub_request(:get, @url).to_return(status: 200, body: output.string, headers: { "Content-Encoding" => "gzip", "Content-Type" => "text/html" })
    assert_equal "<html><h1>Concert</h1></html>", in_job { fetch }[:body]
    assert_equal "<html><h1>Concert</h1></html>", in_job { fetch }[:body]
    assert_requested request, times: 1
    assert_equal 1, profile.requests_count
  end

  test "suspicious 200 challenge cannot teach a healthy response" do
    body = '<html><title>Just a moment...</title><body>Cloudflare: Enable JavaScript and cookies to continue</body></html>'
    stub_request(:get, @url).to_return(status: 200, body: body)
    in_job { fetch }
    refute_equal "healthy", profile.last_outcome
    assert_equal 0, profile.success_streak
  end

  test "observe permits requests without admission while opaque Wringer responses cannot teach source tolerance" do
    @site.update!(fetch_pacing_mode: "observe")
    request = stub_request(:get, @url).to_return(status: 200, body: "<html>Event</html>")
    2.times { Context.with_website(@site) { fetch } }
    assert_requested request, times: 2
    assert_nil profile.next_request_at
    assert_equal 2, profile.requests_count
    assert_equal 0, profile.success_streak # Mechanize may hide a retry in observation mode.
    Context.with_website(@site) { Distillator::Pacing::Controller.opaque!(@url) }
    assert_equal 2, profile.reload.requests_count
  end

  test "DSL retry reuses its completed primary fetch with original provenance before fetching its secondary URL" do
    origin = stub_request(:get, @url).to_return(status: 200, headers: { "Set-Cookie" => "session=original; Path=/; Secure; HttpOnly" }, body: '<html><a href="https://pacing-wire.example/detail">Event</a></html>')
    destination = stub_request(:get, "https://pacing-wire.example/detail").with(headers: { "Cookie" => "session=original" }).to_return(status: 200, body: "<html><h1>Concert</h1></html>")
    algorithm = 'xpath=//a/@href;url=$array.first;xpath=//h1'
    options = { website_id: @site.id, force_scrape: true }
    make_runner = -> { Dsl::Core::AlgorithmRunner.new(url: @url, render_js: false, mode: :internal, scrape_options: options, tracer: Dsl::Tracing::NullTracer.new) }
    assert_raises(Distillator::Pacing::Deferred) { in_job { make_runner.call.run(algorithm) } }
    original_timestamp = Distillator::FetchCache.find_by!(normalized_url: @url).successful_refresh
    assert_not_requested destination
    allow_next
    assert_equal ["https://pacing-wire.example/detail", "Concert"], in_job { make_runner.call.run(algorithm) }
    assert_requested origin, times: 1
    assert_requested destination, times: 1
    assert_equal original_timestamp, Distillator::FetchCache.find_by!(normalized_url: @url).successful_refresh
    receipt = Distillator::FetchPacingReceipt.find_by!(active_job_id: @job.job_id, kind: "logical", position: 1)
    saved = Distillator::Pacing::Ledger.decode(receipt.payload)
    assert_equal original_timestamp.utc.iso8601(6), saved.dig(:result, :wringer, :source_fetched_at)
    assert_equal 2, profile.requests_count
  end

  private
  def in_job(&block)
    Context.with_website(@site) do
      Context.with_job(@job) do
        Context.current.continuation = true # Exercise the wire scope established by Ledger.logical.
        block.call
      end
    end
  end
  def profile = Distillator::FetchHostProfile.find_by!(host: "pacing-wire.example")
  def allow_next
    profile.update!(next_request_at: 1.second.ago, cooldown_until: nil)
  end
  def fetch
    Distillator::NativeFetch.call(url: @url, render_js: false, scrape_options: {})
  end
  def cached_fetch(**options)
    Distillator::FetchCacheStore.fetch(uri: @url, mode: :internal, website: @site, force_scrape_every_hrs: 1, **options)
  end
end
