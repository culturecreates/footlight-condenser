module Preprocessing
  # The explicit discovery target owns a ResourceList's operational obligation.
  # Other policies belong to their recorded owner; never infer links from URLs
  # or arbitrary DSL dependencies.
  module Activity
    def self.website_id(policy)
      list = Webpage.joins(:rdfs_class).where(id: policy.webpage_id, website_id: policy.website_id,
        rdfs_classes: { name: "ResourceList" }).pick(:discovery_target_website_id)
      list || policy.website_id
    end

    def self.scheduled_allowed?(policy, website = Website.find_by(id: website_id(policy)))
      website && Distillator::OperationalActivity.scheduled_allowed?(website) &&
        Website.exists?(id: policy.website_id, test_copy_of_website_id: nil)
    end

    # Serialize dispatch, queued admission and activity changes. Never hold a
    # Website row lock while fetching or executing DSL.
    def self.with_policy(policy)
      PreprocessingPolicy.transaction do
        website = Website.where(id: website_id(policy)).lock.first
        policy.with_lock { yield website }
      end
    end

    def self.refresh_only_cycle_allowed?(website, cycle_id)
      return false unless website && cycle_id
      cycle = Distillator::RefreshCycle.find_by(id: cycle_id, website_id: website.id, operation_kind: "refresh_only")
      cycle && cycle.scheduled_work_allowed?
    end

    def self.run_allowed?(policy, run, website)
      context = run.activity_context
      return false unless website && website.id == website_id(policy)
      return false if context["website_id"] && context["website_id"] != website.id
      if context["refresh_only_cycle_id"]
        return refresh_only_cycle_allowed?(website, context["refresh_only_cycle_id"])
      end
      context["manual"] == true || scheduled_allowed?(policy, website)
    end

    def self.with_queued_run(policy_id, run_id)
      policy = PreprocessingPolicy.find_by(id: policy_id)
      return unless policy
      with_policy(policy) do |website|
        run = policy.runs.find_by(id: run_id)
        next unless run && policy.active_run_id == run.id && run.status == "queued" &&
          policy.enabled? && run.configuration_digest == policy.configuration_digest && run_allowed?(policy, run, website)
        yield
      end
    end

    def self.deferred_rows(policy, run)
      Distillator::FetchDeferredJob.where(job_class: "RefreshPreprocessingStatementJob")
        .where("job_payload->'arguments' = ?::jsonb", [policy.id, run.id].to_json)
    end

    def self.retire_run!(policy, run, message)
      now = Time.current
      run.update!(status: "cancelled", error: message, finished_at: now)
      deferred_rows(policy, run).where.not(status: "completed")
        .update_all(status: "cancelled", retry_at: nil, updated_at: now)
      # Preserve previous successful/failed evidence, schedule and policy configuration.
      policy.update!(active_run_id: nil, lease_expires_at: nil, last_result: "cancelled")
    end

    # Caller already owns the Website lock. Pending operations cannot reappear
    # after reactivation. A running lease must finish or expire first.
    def self.retire_on_transition!(website, from:, to:)
      PreprocessingPolicy.where.not(active_run_id: nil).order(:id).each do |policy|
        # Do not acquire locks on unrelated Websites' policies. The bound
        # context also catches a queued run whose ResourceList was retargeted.
        run = policy.runs.find_by(id: policy.active_run_id)
        next unless website_id(policy) == website.id || run&.activity_context&.fetch("website_id", nil) == website.id
        policy.with_lock do
          run = policy.runs.find_by(id: policy.active_run_id)
          next unless run && run.status.in?(%w[queued running])
          next unless website_id(policy) == website.id || run.activity_context["website_id"] == website.id
          if run.status == "running" && policy.lease_expires_at && policy.lease_expires_at > Time.current
            raise Distillator::OperationalActivity::TransitionBusy, "Preprocessing is still running; no activity change was made"
          end
          retire_run!(policy, run, "Website activity changed from #{from} to #{to}")
        end
      end
    end
  end
end
