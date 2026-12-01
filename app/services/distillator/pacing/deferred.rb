module Distillator
  module Pacing
    # Scheduling control flow must pass through legacy broad StandardError DSL
    # handlers without becoming abort_update or replacing last-good content.
    class Deferred < Exception
      attr_reader :profile_id, :retry_at, :reason, :request_key
      def initialize(profile_id: nil, retry_at: nil, reason:, request_key: nil)
        @profile_id, @retry_at, @reason, @request_key = profile_id, retry_at, reason, request_key
        super("Fetch deferred: #{reason}")
      end
    end
  end
end
