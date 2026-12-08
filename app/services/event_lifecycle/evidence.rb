# frozen_string_literal: true

module EventLifecycle
  module Evidence
    FILES = %w[app/services/event_lifecycle/policy.rb app/services/event_lifecycle/classifier.rb
      app/services/event_lifecycle/no_fetch_sandbox.rb app/services/event_lifecycle/saved_document_evaluator.rb
      app/services/event_lifecycle/evidence.rb app/services/resource_lists/cached_event_dates_probe.rb
      app/services/event_lifecycle/assessment.rb app/services/event_lifecycle/saved_evidence_audit.rb
      app/services/event_lifecycle/configuration.rb app/services/event_lifecycle/stored_page_operation.rb
      app/services/event_lifecycle/refresh_guard.rb app/services/event_lifecycle/scheduled_maintenance.rb
      app/services/event_lifecycle/delivery.rb app/jobs/stored_event_lifecycle_job.rb
      script/audit_saved_event_lifecycle.rb
      app/services/distillator/cached_document_resolver.rb app/services/distillator/read_only_wringer_cache.rb
      app/services/resource_lists/historical_exclusion.rb app/services/resource_lists/saved_event_dates.rb
      app/services/dsl/core/algorithm_runner.rb app/services/dsl/library_expander.rb
      app/helpers/statements_helper.rb Gemfile.lock].freeze

    def self.implementation_digest
      files = FILES.map { |path| [path, Digest::SHA256.file(Rails.root.join(path)).hexdigest] }
      Digest::SHA256.hexdigest(JSON.generate([files, RUBY_VERSION, Time.zone.name]))
    end

    def self.current?(evidence, at: Time.current)
      values = evidence.to_h.with_indifferent_access
      return true unless values.key?(:lifecycle) # Explicit diagnostic/legacy evidence.
      lifecycle, policy = values[:lifecycle], values[:policy]
      return false unless lifecycle.is_a?(Hash) && policy.is_a?(Hash) &&
        lifecycle[:isolation] == NoFetchSandbox::VERSION && lifecycle[:implementation_digest] == implementation_digest &&
        lifecycle[:policy_digest].present? && lifecycle[:policy_digest] == policy[:digest]
      days = policy.dig(:configuration, :max_evidence_age_days)
      return false unless days.is_a?(Integer) && days.between?(1, 36_500)
      observed = Time.iso8601(values.fetch(:fetch).fetch(:source_fetched_at))
      observed <= at + 1.second && observed >= at - days.days
    rescue ArgumentError, TypeError, KeyError, NoMethodError
      false
    end
  end
end
