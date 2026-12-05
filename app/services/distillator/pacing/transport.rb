require "delegate"

module Distillator
  module Pacing
    class Transport < SimpleDelegator
      def self.with_agent(agent, url:)
        unless agent.is_a?(Mechanize) && agent.agent.respond_to?(:http)
          Controller.opaque!(url)
          return yield
        end
        original = agent.agent.http
        return yield if original.is_a?(self)
        wrapper = new(original, logical_url: url)
        hook = ->(_client, uri, response, body) { wrapper.observed(uri, response, body) }
        agent.agent.instance_variable_set(:@http, wrapper)
        agent.post_connect_hooks << hook
        begin
          yield
        rescue StandardError => error
          wrapper.failed(error)
          raise
        ensure
          wrapper.cancel
          agent.post_connect_hooks.delete(hook)
          agent.agent.instance_variable_set(:@http, original)
        end
      end

      def initialize(transport, logical_url:)
        super(transport)
        @logical_url = logical_url
      end

      def request(uri, request)
        state = Context.current
        position = state ? (state.wire_position += 1) : 0
        digest = Digest::SHA256.hexdigest(JSON.generate([uri.to_s, request.method, request.to_hash.sort, request.body]))
        if state&.job && state.continuation && (saved = Ledger.read(kind: "wire", position: position, digest: digest))
          if (restriction = saved[:redirect_defer])
            deadline = Time.at(restriction[:not_before]) if restriction[:not_before]
            if !deadline || Store.with_connection { |connection| Store.now(connection) } < deadline
              raise Deferred.new(profile_id: restriction[:profile_id], reason: "redirect_cooldown", retry_at: deadline)
            end
          end
          @pending = nil
          response = Net::HTTPResponse::CODE_TO_OBJ.fetch(saved.fetch(:code), Net::HTTPUnknownResponse).new("1.1", saved[:code], saved[:message])
          saved.fetch(:headers).each do |key, values|
            Array(values).each do |value|
              if key.downcase == "set-cookie" && saved[:observed_at]
                elapsed = [Time.current.to_f - saved[:observed_at], 0].max.ceil
                value = value.gsub(/(;\s*max-age\s*=\s*)(-?\d+)/i) { "#{$1}#{[$2.to_i - elapsed, 0].max}" }
              end
              response.add_field(key, value)
            end
          end
          body = saved.fetch(:body)
          response.define_singleton_method(:read_body) { |*_, &block| block ? block.call(body) : body }
          @raw = nil
          return yield(response)
        end
        # Keep the wrapper installed for every redirect, including those from
        # an unpaced origin to a host enforced by another website. Off-mode
        # requests retain their original transport and retry behavior.
        @pending = Controller.admit(url: uri.to_s, method: request.method)
        return super(uri, request) { |response| yield response } unless @pending
        @url, @position, @digest = uri.to_s, position, digest
        @raw = { body: "".b, method: request.method, observed_at: Time.current.to_f }
        original_retries = __getobj__.max_retries if __getobj__.respond_to?(:max_retries)
        __getobj__.max_retries = 0 if @pending&.mode == "enforce" && __getobj__.respond_to?(:max_retries=)
        @exact_attempt = original_retries == 0 || @pending&.mode == "enforce"
        super(uri, request) do |response|
          @raw.merge!(code: response.code, message: response.message, headers: response.to_hash)
          captured = @raw.fetch(:body)
          read = response.method(:read_body)
          response.define_singleton_method(:read_body) do |*args, &block|
            read.call(*args) do |chunk|
              captured << chunk if captured.bytesize <= Ledger::MAX_BYTES
              block.call(chunk) if block
            end
          end
          yield response
        end
      rescue StandardError => error
        failed(error)
        raise
      ensure
        __getobj__.max_retries = original_retries if defined?(original_retries) && !original_retries.nil? && __getobj__.respond_to?(:max_retries=)
      end

      def observed(uri, response, body)
        ticket, @pending = @pending, nil
        return unless ticket
        ticket.finish(url: uri.to_s, logical_url: @logical_url, status: response.code.to_i, body: body, headers: response.to_hash,
          exact_attempt: @exact_attempt, method: @raw.fetch(:method))
        if Context.current&.job && Context.current.continuation && %w[GET HEAD].include?(@raw&.fetch(:method, "GET")) &&
            response.code.to_i.between?(200, 399) && (!Context.current.deferral || ticket.deferral&.reason == "redirect_cooldown")
          if ticket.deferral&.reason == "redirect_cooldown"
            @raw[:redirect_defer] = { profile_id: ticket.deferral.profile_id, not_before: ticket.deferral.retry_at&.to_f }
          end
          Ledger.write(kind: "wire", position: @position, digest: @digest, payload: @raw)
        end
        raise ticket.deferral if ticket.deferral&.reason == "redirect_cooldown"
      end

      def failed(error)
        ticket, @pending = @pending, nil
        ticket&.finish(url: @url, logical_url: @logical_url, error: error)
      end

      def cancel
        ticket, @pending = @pending, nil
        ticket&.release
      end
    end
  end
end
