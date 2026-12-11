class MonitoringSetting < ApplicationRecord
  before_validation { self.mailbox = mailbox.to_s.strip.presence }
  validates :mailbox, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_nil: true

  validates :maintenance_threshold, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 10_000 }

  def self.current
    find_by(id: 1) || create_or_find_by!(id: 1)
  end
end
