module Distillator
  module Pacing
    module Context
      State = Struct.new(:job, :cycle_id, :wire_position, :logical_position, :deferral, :continuation, keyword_init: true)
      def self.current = Thread.current[:distillator_pacing_context]
      def self.website = Thread.current[:distillator_pacing_website]

      def self.with_job(job)
        previous = current
        Thread.current[:distillator_pacing_context] = State.new(job: job, cycle_id: job.refresh_cycle_id, wire_position: 0, logical_position: 0)
        yield
      ensure
        Thread.current[:distillator_pacing_context] = previous
      end

      def self.with_website(value)
        previous = website
        Thread.current[:distillator_pacing_website] = value
        yield
      ensure
        Thread.current[:distillator_pacing_website] = previous
      end

      def self.with_cycle(id)
        previous = current
        Thread.current[:distillator_pacing_context] = State.new(cycle_id: id, wire_position: 0, logical_position: 0)
        yield
      ensure
        Thread.current[:distillator_pacing_context] = previous
      end

      def self.url_key(url)
        uri = Addressable::URI.parse(url.to_s)
        uri.fragment = nil
        Digest::SHA256.hexdigest(uri.normalize.to_s)
      end

      def self.force_retry?(url)
        Array(current&.job&.pacing_retry_keys).include?(url_key(url))
      end
    end
  end
end
