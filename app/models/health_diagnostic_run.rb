class HealthDiagnosticRun < ApplicationRecord
  belongs_to :website
  belongs_to :webpage, optional: true
  STATUSES = %w[queued running completed failed].freeze
  validates :status, inclusion: { in: STATUSES }
  validates :configuration_digest, presence: true
  validate :same_website
  validate :preserve_terminal_evidence, on: :update

  def self.for_scope(website, webpage = nil)
    where(website_id: website.id, webpage_id: webpage&.id)
  end

  def with_execution_lock
    self.class.with_connection do |connection|
      key = "hashtextextended(#{connection.quote("health_diagnostic:#{id}")}, 0)"
      acquired = self.class.uncached { connection.select_value("SELECT pg_try_advisory_lock(#{key})") }
      return false unless acquired
      begin
        yield
      ensure
        self.class.uncached { connection.execute("SELECT pg_advisory_unlock(#{key})") }
      end
    end
  end

  private

  def same_website
    errors.add(:webpage, "must belong to the website") if webpage && webpage.website_id != website_id
  end

  def preserve_terminal_evidence
    errors.add(:base, "Completed diagnostic evidence is immutable; create a new run") if self.class.where(id: id).pick(:status).in?(%w[completed failed]) && changed?
  end
end
