require "base64"

module Distillator
  module Pacing
    # Job-private continuation receipts are separate from ordinary URL caches.
    # Replays retain response bytes, types and original fetch timestamps, and
    # never provide server-tolerance observations or migration qualification.
    class Ledger
      MAX_BYTES = 8.megabytes
      MAX_JOB_BYTES = 32.megabytes
      MAX_AGE = 24.hours

      def self.encode(value)
        case value
        when Hash then { "hash" => value.map { |key, item| [encode(key), encode(item)] } }
        when Array then { "array" => value.map { |item| encode(item) } }
        when String then { "string" => Base64.strict_encode64(value.b), "encoding" => value.encoding.name }
        when Symbol then { "symbol" => value.to_s }
        when NilClass, TrueClass, FalseClass, Numeric then value
        else raise ArgumentError, "Unsupported continuation value #{value.class}"
        end
      end

      def self.decode(value)
        return value unless value.is_a?(Hash)
        return value.fetch("hash").to_h { |key, item| [decode(key), decode(item)] } if value.key?("hash")
        return value.fetch("array").map { |item| decode(item) } if value.key?("array")
        return Base64.strict_decode64(value.fetch("string")).force_encoding(value.fetch("encoding")) if value.key?("string")
        value.fetch("symbol").to_sym
      end

      def self.read(kind:, position:, digest:)
        job = Context.current&.job
        return unless job
        row = Store.with_connection do |connection|
          connection.select_one("SELECT * FROM distillator_fetch_pacing_receipts WHERE active_job_id = #{connection.quote(job.job_id)} AND kind = #{connection.quote(kind)} AND position = #{Integer(position)}")
        end
        return unless row
        if row.fetch("created_at") < Time.current - MAX_AGE || row.fetch("request_digest") != digest
          raise Deferred.new(reason: "refresh_context_changed_or_expired")
        end
        decode(row.fetch("payload").is_a?(String) ? JSON.parse(row.fetch("payload")) : row.fetch("payload"))
      end

      def self.write(kind:, position:, digest:, payload:)
        job = Context.current&.job
        return unless job
        encoded = encode(payload)
        size = JSON.generate(encoded).bytesize
        Store.with_connection do |connection|
          total = connection.select_value("SELECT COALESCE(SUM(octet_length(payload::text)), 0) FROM distillator_fetch_pacing_receipts WHERE active_job_id = #{connection.quote(job.job_id)}").to_i
          raise Deferred.new(reason: "continuation_storage_limit") if size > MAX_BYTES || total + size > MAX_JOB_BYTES
          now = Store.now(connection)
          connection.execute("INSERT INTO distillator_fetch_pacing_receipts (active_job_id, kind, position, request_digest, payload, created_at, updated_at) VALUES (#{connection.quote(job.job_id)}, #{connection.quote(kind)}, #{Integer(position)}, #{connection.quote(digest)}, #{connection.quote(JSON.generate(encoded))}::jsonb, #{connection.quote(now)}, #{connection.quote(now)})")
        end
      end

      def self.logical(url:, render_js:, scrape_options:, agent: nil)
        state = Context.current
        return yield unless state&.job && (Controller.relevant?(url) || FetchPacingReceipt.exists?(active_job_id: state.job.job_id))
        position = state.logical_position += 1
        digest = Digest::SHA256.hexdigest(JSON.generate([url, render_js, scrape_options.except(:page_fetch, :agent, :logger, :website, :log_context, :raw_url_order_capture).to_s]))
        if (saved = read(kind: "logical", position: position, digest: digest))
          state.wire_position = saved.fetch(:wire_position)
          result = saved.fetch(:result)
          result[:wringer] = result.fetch(:wringer, {}).merge(cache_hit: true, cache_write: false, pacing_replay: true, cache_reason: "pacing_continuation")
          if agent.is_a?(Mechanize) && saved[:cookies]
            agent.cookie_jar.clear
            agent.cookie_jar.load(StringIO.new(saved[:cookies]), format: :cookiestxt, session: true)
          end
          return result
        end
        previous_continuation = state.continuation
        begin
          state.continuation = true
          result = yield
        ensure
          state.continuation = previous_continuation
        end
        if result.is_a?(Hash) && result[:status].to_s == "ok" && !state.deferral
          cookies = StringIO.new
          agent.cookie_jar.save(cookies, format: :cookiestxt, session: true) if agent.is_a?(Mechanize)
          write(kind: "logical", position: position, digest: digest,
            payload: { wire_position: state.wire_position, result: result, cookies: cookies.string })
        end
        result
      end
    end
  end
end
