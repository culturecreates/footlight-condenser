module Distillator
  class FetchAttempt < ApplicationRecord
    self.table_name = "distillator_fetch_attempts"
    belongs_to :profile, class_name: "Distillator::FetchHostProfile"
  end
end
