module Distillator
  module Pacing
    class Controller
      RANK = { "off" => 0, "inherit" => 0, "observe" => 1, "enforce" => 2 }.freeze
      FEEDBACK_COLUMNS = %w[delay_ms latency_ema_ms success_streak failure_streak requests_count cooldown_until
        suspended_at suspension_reason last_increase_at last_throttled_at last_outcome last_status].freeze

      def self.host(url)
        uri = Addressable::URI.parse(url.to_s)
        uri.normalized_host&.downcase&.delete_suffix(".") if %w[http https].include?(uri.scheme)
      rescue Addressable::URI::InvalidURIError
        nil
      end

      def self.site
        value = Context.website
        value.is_a?(Website) ? value : Website.find_by(id: value)
      end

      def self.relevant?(url)
        return false if ENV["REPLAY_FETCH"].present?
        website = site
        RANK.fetch(ENV.fetch("DISTILLATOR_FETCH_PACING_MODE", "off"), 0).positive? ||
          RANK.fetch(website&.fetch_pacing_mode.to_s, 0).positive? ||
          FetchHostProfile.uncached { FetchHostProfile.exists?(host: host(url)) }
      end

      def self.prepare(connection, url)
        name = host(url)
        raise ArgumentError, "Pacing requires an HTTP(S) host" unless name
        now = Store.now(connection)
        connection.execute("INSERT INTO distillator_fetch_host_profiles (host, created_at, updated_at) VALUES (#{connection.quote(name)}, #{connection.quote(now)}, #{connection.quote(now)}) ON CONFLICT (host) DO NOTHING")
        profile = connection.select_one("SELECT * FROM distillator_fetch_host_profiles WHERE host = #{connection.quote(name)} FOR UPDATE")
        website = site
        if website
          connection.execute("INSERT INTO distillator_fetch_host_sites (profile_id, website_id, created_at, updated_at) VALUES (#{profile.fetch('id')}, #{website.id}, #{connection.quote(now)}, #{connection.quote(now)}) ON CONFLICT (profile_id, website_id) DO NOTHING")
        end
        members = connection.select_all("SELECT w.fetch_pacing_mode, w.fetch_pacing_min_delay_ms FROM websites w JOIN distillator_fetch_host_sites s ON s.website_id = w.id WHERE s.profile_id = #{profile.fetch('id')}").to_a
        ranks = [profile["mode"], ENV.fetch("DISTILLATOR_FETCH_PACING_MODE", "off"), website&.fetch_pacing_mode] + members.map { |row| row["fetch_pacing_mode"] }
        mode = RANK.key(ranks.map { |value| RANK.fetch(value, 0) }.max)
        if profile["last_enforced_at"] && (profile["suspended_at"] ||
            [profile["cooldown_until"], profile["next_request_at"]].compact.any? { |time| time > now })
          mode = "enforce"
        end
        floor = ([profile.fetch("min_delay_ms"), website&.fetch_pacing_min_delay_ms] + members.map { |row| row["fetch_pacing_min_delay_ms"] }).compact.max
        [profile, mode, floor, website&.id, now]
      end

      def self.enforcement_required?(url)
        return true if ENV["DISTILLATOR_FETCH_PACING_MODE"] == "enforce"
        FetchHostProfile.uncached do
          website = site
          return true if website && Website.where(id: website.id).pick(:fetch_pacing_mode) == "enforce"
          profile = FetchHostProfile.find_by(host: host(url))
          profile && (profile.mode == "enforce" || profile.sites.joins(:website).where(websites: { fetch_pacing_mode: "enforce" }).exists? ||
            (profile.last_enforced_at && (profile.suspended_at || [profile.cooldown_until, profile.next_request_at].compact.any? { |time| time > Time.current })))
        end
      end

      def self.skip_observation?(error, url)
        return false unless error.reason == "pacing_controller_busy" && !enforcement_required?(url)
        Rails.logger.warn(event: "pacing.observation_skipped", reason: error.reason)
        true
      end

      def self.opaque!(url)
        return unless relevant?(url)
        connection = Store.checkout
        begin
          details = connection.transaction do
            connection.execute("SET LOCAL lock_timeout = '100ms'")
            prepare(connection, url)
          end
          profile, mode = details
          raise Deferred.new(profile_id: profile.fetch("id"), reason: "opaque_transport_requires_native_fetch") if mode == "enforce"
        rescue ActiveRecord::LockWaitTimeout
          raise Deferred.new(reason: "pacing_controller_busy", retry_at: Time.current + 5.seconds)
        ensure
          Store.pool.checkin(connection)
        end
      rescue Deferred => error
        raise unless skip_observation?(error, url)
      end

      def self.admit(url:, method:)
        raise Context.current.deferral if Context.current&.deferral
        return unless relevant?(url)
        connection = Store.checkout
        ticket = nil
        begin
          deferred = nil
          connection.transaction do
            connection.execute("SET LOCAL lock_timeout = '100ms'")
            profile, mode, floor, website_id, now = prepare(connection, url)
            next if RANK.fetch(mode, 0).zero?
            if mode == "enforce"
              if !%w[GET HEAD].include?(method)
                deferred = Deferred.new(profile_id: profile["id"], reason: "non_idempotent_transport_needs_review")
                next
              end
              lock = "hashtextextended(#{connection.quote("distillator.fetch_pacing:#{profile.fetch('host')}")}, 0)"
              acquired = connection.select_value("SELECT pg_try_advisory_lock(#{lock})")
              unless acquired
                deferred = Deferred.new(profile_id: profile["id"], reason: "host_request_in_flight", retry_at: [profile["next_request_at"], now + 1.second].compact.max)
                next
              end
              ticket = Ticket.new(connection: connection, profile: profile, mode: mode, floor: floor, website_id: website_id, lock: lock)
              unfinished = connection.select_value("SELECT EXISTS(SELECT 1 FROM distillator_fetch_attempts WHERE profile_id = #{profile.fetch('id')} AND mode = 'enforce' AND status = 'running')")
              if unfinished && !profile["suspended_at"]
                Store.update(connection, "distillator_fetch_host_profiles", profile["id"], suspended_at: now, suspension_reason: "unconfirmed_prior_request")
                profile["suspended_at"] = now
                profile["suspension_reason"] = "unconfirmed_prior_request"
              end
              if profile["suspended_at"]
                deferred = Deferred.new(profile_id: profile["id"], reason: profile["suspension_reason"] || "host_suspended")
              else
                due = [profile["next_request_at"], profile["cooldown_until"]].compact.max
                deferred = Deferred.new(profile_id: profile["id"], reason: "host_cooldown", retry_at: due) if due && due > now
              end
              next if deferred
              Store.update(connection, "distillator_fetch_host_profiles", profile["id"], next_request_at: now + [profile["delay_ms"], floor].max / 1000.0, last_request_at: now, last_enforced_at: now)
            else
              ticket = Ticket.new(connection: connection, profile: profile, mode: mode, floor: floor, website_id: website_id)
            end
            ticket.start!(now)
          end
          raise deferred if deferred
          unless ticket
            Store.pool.checkin(connection)
            return
          end
          ticket
        rescue ActiveRecord::LockWaitTimeout
          ticket ? ticket.release : Store.pool.checkin(connection)
          raise Deferred.new(reason: "pacing_controller_busy", retry_at: Time.current + 5.seconds)
        rescue Exception
          ticket ? ticket.release : Store.pool.checkin(connection)
          raise
        end
      rescue Deferred => error
        raise unless skip_observation?(error, url)
        nil
      end

      class Ticket
        attr_reader :mode, :profile, :token, :deferral
        def initialize(connection:, profile:, mode:, floor:, website_id:, lock: nil)
          @connection, @profile, @mode, @floor, @website_id, @lock = connection, profile, mode, floor, website_id, lock
        end

        def start!(now)
          @token = SecureRandom.uuid
          @started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          @connection.execute("INSERT INTO distillator_fetch_attempts (profile_id, website_id, token, mode, status, started_at, created_at, updated_at) VALUES (#{profile.fetch('id')}, #{@connection.quote(@website_id)}, #{@connection.quote(token)}, #{@connection.quote(mode)}, 'running', #{@connection.quote(now)}, #{@connection.quote(now)}, #{@connection.quote(now)})")
        end

        def finish(url:, logical_url: url, status: nil, body: nil, headers: {}, error: nil, exact_attempt: true, method: "GET")
          outcome = Policy.classify(status: status, body: body, headers: headers, url: url, error: error, method: method)
          duration = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - @started) * 1000
          @connection.transaction do
            now = Store.now(@connection)
            fresh = @connection.select_one("SELECT * FROM distillator_fetch_host_profiles WHERE id = #{profile.fetch('id')} FOR UPDATE")
            policy_input = fresh.merge("min_delay_ms" => @floor, "max_delay_ms" => [@floor, fresh["max_delay_ms"]].max)
            updated = Policy.update(policy_input, outcome: outcome, duration_ms: duration, status: status, headers: headers, now: now, exact_attempt: exact_attempt)
            Store.update(@connection, "distillator_fetch_host_profiles", profile["id"], updated.slice(*FEEDBACK_COLUMNS).merge("updated_at" => now))
            @connection.execute("UPDATE distillator_fetch_attempts SET status = 'completed', outcome = #{@connection.quote(outcome)}, http_status = #{@connection.quote(status)}, duration_ms = #{duration}, finished_at = #{@connection.quote(now)}, updated_at = #{@connection.quote(now)} WHERE token = #{@connection.quote(token)}")
            if @website_id
              @connection.execute("UPDATE distillator_fetch_host_sites SET requests_count = requests_count + 1, last_outcome = #{@connection.quote(outcome)}, last_seen_at = #{@connection.quote(now)}, updated_at = #{@connection.quote(now)} WHERE profile_id = #{profile['id']} AND website_id = #{@website_id}")
            end
            redirect_wait = status.to_i.between?(300, 399) && updated["cooldown_until"] && updated["cooldown_until"] > now
            if mode == "enforce" && (redirect_wait || %w[forbidden challenge content_issue throttled unavailable server_error timeout network_error].include?(outcome))
              @deferral = Deferred.new(profile_id: profile["id"], reason: redirect_wait ? "redirect_cooldown" : outcome,
                retry_at: (updated["cooldown_until"] unless updated["suspended_at"]), request_key: (Context.url_key(logical_url) unless redirect_wait))
              Context.current.deferral = @deferral if Context.current
            end
          end
        rescue StandardError => feedback_error
          raise unless mode == "observe"
          Rails.logger.warn(event: "pacing.observation_skipped", error_class: feedback_error.class.name)
        ensure
          release
        end

        def release
          return if @released
          @released = true
          @connection.select_value("SELECT pg_advisory_unlock(#{@lock})") if @lock
        ensure
          Store.pool.checkin(@connection) if @released && !@checked_in
          @checked_in = true
        end
      end
    end
  end
end
