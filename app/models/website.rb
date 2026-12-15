class Website < ApplicationRecord
  # Rollout modes are website-level production states.
  # They intentionally do not expose Distillator's internal execution naming.
  DISTILLATOR_MODES = %w[legacy shadow active].freeze
  PAIRING_VERIFICATION_MODES = %w[fast strict].freeze
  RESOURCE_LIST_PAIRING_MODES = %w[auto natural keyed].freeze
  RESOURCE_LIST_LANGUAGE_MODES = %w[all single bilingual].freeze

  belongs_to :test_copy_of_website, class_name: "Website", optional: true
  validates :seedurl, presence: true, uniqueness: { case_sensitive: false }

  # Keep explicit decisions immutable while this website exists; an explicitly
  # deleted website also removes its scoped QA/operator review journal.
  has_many :pairing_review_decisions, dependent: :delete_all
  has_many :pairing_verification_runs, dependent: :delete_all
  has_many :resource_list_test_runs, dependent: :delete_all
  has_many :resource_list_refresh_runs, dependent: :delete_all
  has_many :resource_list_exclusions, dependent: :delete_all
  has_many :resource_list_date_evidences, dependent: :delete_all
  has_many :resource_list_historical_checks, dependent: :delete_all
  has_many :event_lifecycle_runs, dependent: :delete_all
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
  validates :operational_status, inclusion: { in: %w[active inactive] }
  validates :business_importance, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 99 }
  validates :distillator_mode, inclusion: { in: DISTILLATOR_MODES }
  validates :pairing_verification_mode, inclusion: { in: PAIRING_VERIFICATION_MODES }
  validate :validate_resource_list_refresh_plan

  # ActiveRecord postpones Hash-valued attributes (including a JSONB plan)
  # until after scalar attributes. Apply the virtual mode last so a form or
  # update! supplying both values cannot silently discard the mode change.
  def assign_attributes(attributes)
    return super unless attributes.respond_to?(:key?)
    pairing_key = attributes.key?("resource_list_pairing_mode") ? "resource_list_pairing_mode" : :resource_list_pairing_mode
    if attributes.key?(pairing_key)
      pairing_mode = attributes[pairing_key]
      assign_attributes(attributes.except(pairing_key))
      self.resource_list_pairing_mode = pairing_mode
      return
    end
    mode_key = if attributes.key?("resource_list_language_mode")
      "resource_list_language_mode"
    elsif attributes.key?(:resource_list_language_mode)
      :resource_list_language_mode
    end
    return super unless mode_key

    mode = attributes[mode_key]
    super(attributes.except(mode_key))
    self.resource_list_language_mode = mode
  end

  # Store the reversible language switch alongside the reviewed per-list plan.
  # The original list configurations remain present even in single-language mode.
  def resource_list_language_mode
    resource_list_refresh_plan.is_a?(Hash) ? resource_list_refresh_plan.fetch("__language_mode", "all") : "all"
  end

  def resource_list_language_mode=(mode)
    # Do not disguise invalid JSON submitted in the adjacent plan editor.
    return unless resource_list_refresh_plan.is_a?(Hash)
    data = resource_list_refresh_plan.deep_dup
    mode == "all" ? data.delete("__language_mode") : data["__language_mode"] = mode
    self.resource_list_refresh_plan = data
  end

  def active_resource_list_language?(language)
    case resource_list_language_mode
    when "single" then language == default_language
    when "bilingual" then %w[en fr].include?(language)
    else true
    end
  end

  def resource_list_pairing_mode
    return "auto" unless resource_list_refresh_plan.is_a?(Hash)
    # Retain the correspondence contract of previously saved explicit plans.
    resource_list_refresh_plan.fetch("__pairing_mode") { resource_list_refresh_plan.keys.any? { |id| id.match?(/\A\d+\z/) } ? "keyed" : "auto" }
  end

  def resource_list_pairing_mode=(mode)
    return unless resource_list_refresh_plan.is_a?(Hash)
    self.resource_list_refresh_plan = resource_list_refresh_plan.merge("__pairing_mode" => mode)
  end

  def coordinated_resource_list_refresh?
    auto_pair_events? || exclude_past_events? || resource_list_language_mode != "all" ||
      (resource_list_refresh_plan.is_a?(Hash) && resource_list_refresh_plan.keys.any? { |id| id.match?(/\A\d+\z/) })
  end

  def resource_list_refresh_plan=(value)
    super(value.is_a?(String) ? JSON.parse(value.presence || "{}") : value)
  rescue JSON::ParserError
    super(value)
  end

  def validate_resource_list_refresh_plan
    unless RESOURCE_LIST_LANGUAGE_MODES.include?(resource_list_language_mode)
      errors.add(:resource_list_language_mode, "must be all, single or bilingual")
      return
    end
    unless RESOURCE_LIST_PAIRING_MODES.include?(resource_list_pairing_mode)
      errors.add(:resource_list_pairing_mode, "must be auto, natural or keyed")
      return
    end
    # Stored-page historical assessment needs no ResourceList at initialization.
    # Pairing, language selection and explicit traversal still require a plan.
    return if resource_list_refresh_plan.is_a?(Hash) && (resource_list_refresh_plan.keys - %w[__language_mode __pairing_mode]).empty? &&
      !auto_pair_events? && resource_list_language_mode == "all"
    # Two active ResourceList languages do not require joining Event identities.
    # Historical exclusion is independent from optional EN/FR pairing.
    ResourceLists::DynamicDiscoveryPlan.parse(website: self, raw: resource_list_refresh_plan)
  rescue ResourceLists::DynamicDiscoveryPlan::Invalid => error
    errors.add(:resource_list_refresh_plan, error.message)
  end
  validates :fetch_pacing_mode, inclusion: { in: %w[off observe enforce] }
  validates :fetch_pacing_min_delay_ms, numericality: { only_integer: true, greater_than_or_equal_to: 1000, less_than_or_equal_to: 60000 }, allow_nil: true

  VALID_PROVINCES = %w[QC ON BC AB MB SK NS NB NL PE NT YT NU].freeze
  validates :province, inclusion: { in: VALID_PROVINCES }, allow_nil: true
  validates :city, length: { maximum: 100 }, allow_nil: true

  before_validation :default_values, :normalize_province, :normalize_city
  before_validation :auto_set_monitorable
  before_update :retire_scheduled_work_on_activity_change, if: :will_save_change_to_operational_status?

  def default_values
    self.default_language ||= 'en'
    self.distillator_mode ||= "legacy"
  end

  def strict_pairing_verification?
    pairing_verification_mode == "strict"
  end

  def distillator_fetch_mode
    distillator_mode.to_sym
  end

  def business_client?
    Distillator::Cohorts::Matcher.match?(self, "client_sites")
  end

  def business_priority_label
    "#{business_client? ? 'Client' : 'Non-client'} · #{business_importance.zero? ? 'Unranked' : business_importance}"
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
    return false unless Distillator::OperationalActivity.scheduled_allowed?(self)

    schedule_every_days.to_i.positive? && schedule_time.present? && last_refresh.present?
  end

  def monitoring_excluded?
    seedurl.to_s.match?(/(^[0-9]|test|rlist|footlight)/i)
  end

  private

  def retire_scheduled_work_on_activity_change
    Distillator::OperationalActivity.retire_on_transition!(self)
  rescue Distillator::OperationalActivity::TransitionBusy => error
    errors.add(:operational_status, error.message)
    throw :abort
  end


  def auto_set_monitorable
    self.monitorable = false if monitoring_excluded?
  end

  def normalize_province
    normalized = province.to_s.strip.upcase
    self.province = VALID_PROVINCES.include?(normalized) ? normalized : nil
  end

  def normalize_city
    self.city = city.to_s.strip.presence
  end
end
