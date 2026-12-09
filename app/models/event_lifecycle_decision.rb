class EventLifecycleDecision < ApplicationRecord
  belongs_to :event_lifecycle_run
  belongs_to :webpage, optional: true
  validates :outcome, inclusion: { in: %w[excluded retained held unavailable] }
  validates :original_webpage_id, :url, :language, :rdf_uri, :reason, presence: true
  before_update :preserve_recorded_decision

  private

  def preserve_recorded_decision
    errors.add(:base, "Historical decisions are immutable; create another execution to reconsider evidence")
    throw :abort
  end
end
