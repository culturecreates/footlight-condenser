class Website < ApplicationRecord
  # Rollout modes are website-level production states.
  # They intentionally do not expose Distillator's internal execution naming.
  DISTILLATOR_MODES = %w[legacy shadow active].freeze

  has_many :transition_exclusions, class_name: "Distillator::TransitionExclusion", dependent: :destroy
  has_many :transition_runs, class_name: "Distillator::TransitionRun", dependent: :destroy
  has_many :webpages, dependent: :destroy
  has_many :sources, dependent: :destroy
  has_many :fetch_host_sites, class_name: "Distillator::FetchHostSite", dependent: :delete_all
  has_many :refresh_cycles, class_name: "Distillator::RefreshCycle", dependent: :destroy
  has_many :transition_evidences,
           class_name: "Distillator::TransitionEvidence",
           dependent: :destroy,
           inverse_of: :website
  has_many :rollout_events,
           class_name: "Distillator::RolloutEvent",
           dependent: :destroy,
           inverse_of: :website

  validates :graph_name, presence: true, format: { with: /\Ahttp.*\..*\w\z/ } # must start with http, contain a "." and not end with "/"
  validates :default_language, inclusion: { in: %w(en fr) }
  validates :distillator_mode, inclusion: { in: DISTILLATOR_MODES }
  validates :fetch_pacing_mode, inclusion: { in: %w[off observe enforce] }
  validates :fetch_pacing_min_delay_ms, numericality: { only_integer: true, greater_than_or_equal_to: 1000, less_than_or_equal_to: 60000 }, allow_nil: true

  before_save :default_values
  before_validation :auto_set_monitorable

  def default_values
    self.default_language ||= 'en'
    self.distillator_mode ||= "legacy"
  end

  def distillator_fetch_mode
    distillator_mode.to_sym
  end

  def distillator_cohort_memberships
    Distillator::Cohorts::Matcher.memberships_for(self)
  end

  def distillator_primary_cohort
    distillator_cohort_memberships.first
  end

  def distillator_primary_cohort_key
    distillator_primary_cohort&.dig(:key)
  end

  def distillator_primary_cohort_label
    distillator_primary_cohort&.dig(:label)
  end

  def lavitrine_pipeline?
    Distillator::Cohorts::Matcher.match?(self, Distillator::Cohorts::LavitrinePipeline.key)
  end

  def latest_transition_evidence(check_kind = nil)
    Distillator::TransitionEvidence.latest_for_website(self, check_kind)
  end

  def latest_transition_evidences_by_kind
    Distillator::TransitionEvidence.latest_for_website_ids([id]).fetch(id, {})
  end

  def latest_transition_run
    transition_runs.current_checks.order(id: :desc).first
  end

  def latest_completed_transition_run
    transition_runs.current_checks.completed.order(completed_at: :desc, id: :desc).first
  end

  def latest_transition_evidence_checked_at
    latest_completed_transition_run&.completed_at
  end

  def pending_transition_batch_check?
    latest_transition_run&.status.in?(%w[queued running])
  end

  def transition_run_blocker(latest = latest_transition_run)
    return "Run a transition check to establish paired extraction evidence." unless latest
    return "Historical audits are separate from activation checks." if latest.options.include_retired?
    return "Transition check is #{latest.status}. Wait for all phases to finish." if latest.status.in?(%w[queued running])
    return latest.error_message.presence || "Transition check failed. Run a new check." if latest.status == "failed"
    return Distillator::TransitionFingerprint::STALE_MESSAGE unless latest.configuration_digest == Distillator::TransitionFingerprint.call(self)
    return "The ResourceList evidence used to omit past events has expired. Refresh the lists and run a new check." if latest.inventory_evidence_expired?

    nil
  end

  def request_transition_batch_check!
    Distillator::TransitionRun.request!(website: self).run
  end

  # These are the persisted prerequisites the refresh scheduler can act on.
  def refresh_scheduled?
    schedule_every_days.to_i.positive? && schedule_time.present? && last_refresh.present?
  end

  def monitoring_excluded?
    seedurl.to_s.match?(/(^[0-9]|test|rlist|footlight)/i)
  end

  private

  def auto_set_monitorable
    self.monitorable = false if monitoring_excluded?
  end
end
