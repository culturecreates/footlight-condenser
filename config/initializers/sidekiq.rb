Sidekiq.configure_server do |config|
  config.redis = { ssl_params: { verify_mode: OpenSSL::SSL::VERIFY_NONE } }

  # Heartbeat checks are configurable; Redis coalescing prevents a buildup
  # when the single worker is busy. A lost job becomes eligible again after
  # the reservation lease expires, including across process restarts.
  next_sweep_at = 0
  next_ranking_audit_at = 0
  quiet = false
  config.on(:quiet) { quiet = true }
  config.on(:beat) do
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    if !quiet && Rails.application.config.active_job.queue_adapter == :sidekiq && now >= next_ranking_audit_at
      begin
        Rails.application.executor.wrap { Health::RankingAuditScheduler.enqueue_due! }
        next_ranking_audit_at = now + 300
      rescue StandardError => error
        Rails.logger.warn(event: "health.ranking_audit_heartbeat_failed", error_class: error.class.name)
        next_ranking_audit_at = now + 60
      end
    end
    if !quiet && Rails.application.config.active_job.queue_adapter == :sidekiq && now >= next_sweep_at
      begin
        Rails.application.executor.wrap do
          Distillator::TransitionBatchReconcileScheduler.enqueue_once!
          # A legitimate outstanding Redis reservation is throttled; an enqueue
          # exception leaves the timer unchanged so the next beat can retry.
          next_sweep_at = now + Distillator::TransitionBatchReconcileScheduler.interval_seconds
        end
      rescue StandardError => error
        Rails.logger.warn(event: "distillator.reconcile_heartbeat_enqueue_failed", error_class: error.class.name)
      end
    end
  end
end

Sidekiq.configure_client do |config|
  config.redis = { ssl_params: { verify_mode: OpenSSL::SSL::VERIFY_NONE } }
end
