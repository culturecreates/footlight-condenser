# frozen_string_literal: true

class PairingReviewDecision < ApplicationRecord
  ACTIONS = %w[pair unpair automatic].freeze

  belongs_to :website
  validates :en_url, presence: true, length: { maximum: 2048 }
  validates :fr_url, length: { maximum: 2048 }, allow_nil: true
  validates :action, inclusion: { in: ACTIONS }
  validates :reviewer, presence: true, length: { maximum: 120 }
  validates :note, length: { maximum: 1000 }, allow_nil: true
  validates :inventory_digest, length: { is: 64 }, allow_nil: true
  validate :counterpart_consistency
  before_update :reject_mutation
  before_destroy :reject_mutation

  scope :for_website, ->(website) { where(website_id: website.id).order(:id) }

  def self.latest_for(website)
    for_website(website).each_with_object({}) { |record, state| state[record.en_url] = record }
  end

  private

  def counterpart_consistency
    return if action == "pair" ? fr_url.present? : fr_url.blank?

    errors.add(:fr_url, "is required only for an explicit reviewed pair")
  end

  def reject_mutation
    errors.add(:base, "Pairing review history is append-only")
    throw :abort
  end
end
