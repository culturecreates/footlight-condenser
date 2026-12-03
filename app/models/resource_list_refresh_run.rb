# frozen_string_literal: true

class ResourceListRefreshRun < ApplicationRecord
  belongs_to :website
  validates :status, inclusion: { in: %w[running awaiting_dates imported imported_with_issues failed] }
end
