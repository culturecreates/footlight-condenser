# frozen_string_literal: true

require "securerandom"

module Distillator
  # The worker heartbeat is a periodic *opportunity* to schedule recovery,
  # not permission to append another job while a previous one is outstanding.
  # Redis is shared by worker processes; a process-local flag is insufficient.
  class TransitionBatchReconcileScheduler
    DEFAULT_INTERVAL_SECONDS = 120
    MIN_INTERVAL_SECONDS = 30
    MAX_INTERVAL_SECONDS = 3600

    # Lost jobs must eventually be replaced. Long queue delays should not
    # create one duplicate per heartbeat; the lease is a safety backstop.
    LEASE_SECONDS = 6.hours.to_i
    RESERVATION_KEY = "distillator:#{Rails.env}:transition_batch_reconcile:outstanding:v1".freeze
    RELEASE_IF_OWNER = <<~LUA.freeze
      if redis.call("GET", KEYS[1]) == ARGV[1] then
        return redis.call("DEL", KEYS[1])
      end
      return 0
    LUA

    def self.interval_seconds(raw = ENV["DISTILLATOR_TRANSITION_RECONCILE_INTERVAL_SECONDS"])
      value = Integer(raw, exception: false) if raw
      value && value.between?(MIN_INTERVAL_SECONDS, MAX_INTERVAL_SECONDS) ? value : DEFAULT_INTERVAL_SECONDS
    end

    def self.enqueue_once!
      token = SecureRandom.hex(16)
      reserved = Sidekiq.redis { |redis| redis.set(RESERVATION_KEY, token, nx: true, ex: LEASE_SECONDS) }
      return false unless reserved

      begin
        job = TransitionBatchReconcileJob.perform_later(token)
        raise "Transition reconciliation enqueue returned no job" unless job

        true
      rescue StandardError
        # Enqueue failures must not leave a reservation that blocks recovery.
        begin
          release!(token)
        rescue StandardError => error
          Rails.logger.warn(event: "distillator.reconcile_reservation_release_failed", error_class: error.class.name)
        end
        raise
      end
    end

    def self.release!(token)
      return if token.blank?

      # Compare-and-delete: a delayed job must not clear a newer reservation
      # established after its original lease expired.
      Sidekiq.redis { |redis| redis.eval(RELEASE_IF_OWNER, keys: [RESERVATION_KEY], argv: [token]) }
    end
  end
end
