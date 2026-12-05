# frozen_string_literal: true

require "uri"

module ResourceLists
  # Opt-in, in-process request pacing for isolated QA acceptance runs.
  # Never changes scheduled production fetch semantics. Sequential only:
  # a future QA runner must not start parallel workers for one origin.
  class QaFetchPacer
    Stopped = Class.new(StandardError)
    DEFAULT_INTERVAL = 2.0
    DEFAULT_JITTER = 0.0
    DEFAULT_MAX_REQUESTS = 80
    attr_reader :request_count, :halt_reason, :retry_after, :failed_fetches

    def initialize(min_interval: DEFAULT_INTERVAL, jitter: DEFAULT_JITTER, max_requests: DEFAULT_MAX_REQUESTS,
      clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) },
      sleeper: ->(seconds) { Kernel.sleep(seconds) }, random: -> { rand })
      raise ArgumentError, "Invalid QA fetch pacing" unless
        min_interval.is_a?(Numeric) && min_interval.finite? && min_interval >= 1.0 &&
        jitter.is_a?(Numeric) && jitter.finite? && jitter >= 0.0 &&
        max_requests.is_a?(Integer) && max_requests.between?(1, 2_000)
      @interval, @jitter, @limit = min_interval.to_f, jitter.to_f, max_requests
      @clock, @sleeper, @random = clock, sleeper, random
      @next_allowed = {}
      @request_count, @failed_fetches = 0, 0
      @halt_reason, @retry_after = nil, nil
    end

    def before_fetch!(url)
      raise Stopped, "QA fetch stopped: #{@halt_reason}" if @halt_reason
      origin = origin_for(url)
      stop!("request_budget_exhausted") if @request_count >= @limit
      remaining = @next_allowed.fetch(origin, 0.0) - @clock.call
      @sleeper.call(remaining) if remaining.positive?
      @request_count += 1
      @next_allowed[origin] = @clock.call + @interval + @jitter * @random.call
      true
    end

    # The caller still validates body, provenance, extraction, and Dates.
    # A successful HTTP 200 is NOT proof of a genuine Event page.
    def observe!(response:)
      code = response.is_a?(Hash) ? response[:http_code].to_i : 0
      headers = response.is_a?(Hash) ? response[:headers] : nil
      retry_header = header(headers, "retry-after")
      if code == 429
        stop!("rate_limited", retry_header)
      elsif code == 403
        stop!("access_forbidden", retry_header)
      elsif code == 503 && retry_header
        stop!("server_retry_after", retry_header)
      end
      @failed_fetches += 1 unless response.is_a?(Hash) &&
        response[:status].to_s == "ok" && code.between?(200, 299)
      true
    end

    def status
      { "requests" => @request_count, "failed_fetches" => @failed_fetches,
        "halt_reason" => @halt_reason, "retry_after" => @retry_after }
    end

    private

    def origin_for(url)
      uri = URI.parse(url)
      unless uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil? && uri.fragment.nil?
        raise ArgumentError, "QA pacing requires an HTTPS origin"
      end
      "#{uri.scheme}://#{uri.host.downcase}:#{uri.port}"
    rescue URI::InvalidURIError
      raise ArgumentError, "Invalid QA fetch URL"
    end

    def header(headers, name)
      return nil unless headers.respond_to?(:each)
      pair = headers.find { |key, _value| key.to_s.downcase == name }
      value = pair&.last
      value = value.first if value.is_a?(Array)
      value.to_s.first(100).presence
    end

    def stop!(reason, retry_header = nil)
      @halt_reason = reason
      @retry_after = retry_header
      raise Stopped, "QA fetch stopped: #{reason}"
    end
  end
end
