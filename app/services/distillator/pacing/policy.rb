require "time"

module Distillator
  module Pacing
    class Policy
      HEALTHY_WINDOW = 20
      INCREASE_INTERVAL = 5.minutes
      MAX_SERVER_WAIT = 30.days

      def self.retry_deadline(headers, now:)
        value = headers.to_h.find { |key, _| key.to_s.downcase == "retry-after" }&.last
        value = Array(value).first.to_s.strip
        return if value.empty?
        value.match?(/\A\d+\z/) ? now + Integer(value, 10) : [Time.httpdate(value), now].max
      rescue ArgumentError, RangeError
        nil
      end

      def self.classify(status:, body:, headers:, url:, error: nil, method: "GET")
        return "timeout" if error && (error.is_a?(Timeout::Error) || error.class.name.match?(/Timeout/))
        return "network_error" if error
        return "forbidden" if status == 403
        return "throttled" if status == 429
        return "unavailable" if status == 503
        return "server_error" if status.to_i >= 500
        return "neutral" if method == "HEAD"
        return "neutral" unless status.to_i.between?(200, 299) && ![204, 205].include?(status.to_i)
        signals = headers.to_h.to_h { |key, value| [key.to_s.downcase.tr("-", "_"), Array(value).first] }
        blocking = WringerIssueSet.call(body: body, http_code: status, final_url: url, signals: signals).blocking
        if blocking
          return %w[anti_bot security].include?(blocking.dig(:rule, "category").to_s) ? "challenge" : "content_issue"
        end
        return "content_issue" if body.to_s.strip.empty?
        content_type = headers.to_h.find { |key, _| key.to_s.downcase == "content-type" }&.last.to_s
        JSON.parse(body) if content_type.include?("json")
        "healthy"
      rescue JSON::ParserError
        "content_issue"
      end

      def self.update(profile, outcome:, duration_ms:, status:, headers:, now:, exact_attempt: true)
        data = profile.dup
        data["last_outcome"], data["last_status"] = outcome, status
        data["requests_count"] = data.fetch("requests_count").to_i + 1
        previous_latency = data["latency_ema_ms"]
        data["latency_ema_ms"] = previous_latency ? previous_latency * 0.8 + duration_ms * 0.2 : duration_ms
        floor, ceiling = data.fetch("min_delay_ms"), data.fetch("max_delay_ms")
        delay = data.fetch("delay_ms").clamp(floor, ceiling)
        deadline = retry_deadline(headers, now: now)
        if deadline && deadline > now + MAX_SERVER_WAIT
          data["suspended_at"], data["suspension_reason"] = now, "long_retry_after"
        end
        if deadline
          data["cooldown_until"] = [data["cooldown_until"], deadline].compact.max
        end
        case outcome
        when "neutral"
          data["success_streak"] = 0
        when "healthy"
          data["success_streak"] = 0 unless exact_attempt
          # Late successes never clear an access restriction or server cooldown.
          if exact_attempt && !data["suspended_at"] && (!data["cooldown_until"] || data["cooldown_until"] <= now)
            if previous_latency && duration_ms > [previous_latency * 2, 1000].max
              delay = (delay * 1.25).ceil
              data["success_streak"] = 0
            else
              data["failure_streak"] = 0
              data["success_streak"] += 1
              if data["success_streak"] >= HEALTHY_WINDOW && (!data["last_increase_at"] || data["last_increase_at"] <= now - INCREASE_INTERVAL)
                # Add a small amount to request rate; decrease rate much faster
                # on adverse signals. Manual floors always take precedence.
                delay = (1000.0 / (1000.0 / delay + 0.01)).ceil
                data["last_increase_at"], data["success_streak"] = now, 0
              end
            end
          end
        when "forbidden", "challenge"
          data["suspended_at"], data["suspension_reason"] = now, outcome
          data["success_streak"] = 0
        when "throttled", "unavailable", "server_error", "timeout", "network_error", "content_issue"
          data["success_streak"] = 0
          data["failure_streak"] += 1
          delay = (delay * (outcome == "throttled" ? 2 : 1.5)).ceil
          backoff = [30 * (2**[data["failure_streak"] - 1, 7].min), 3600].min
          data["cooldown_until"] = [data["cooldown_until"], now + backoff].compact.max
          data["last_throttled_at"] = now if outcome == "throttled"
        end
        data["delay_ms"] = delay.clamp(floor, ceiling)
        data
      end
    end
  end
end
