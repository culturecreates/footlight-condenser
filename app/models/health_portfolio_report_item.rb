class HealthPortfolioReportItem < ApplicationRecord
  belongs_to :health_portfolio_report
  validates :status, inclusion: { in: %w[queued running completed failed] }
  validate :preserve_terminal_evidence, on: :update

  private

  def preserve_terminal_evidence
    errors.add(:base, "Completed portfolio evidence is immutable") if status_in_database.in?(%w[completed failed]) && changed?
  end
end
