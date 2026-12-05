module Distillator
  class FetchHostSite < ApplicationRecord
    self.table_name = "distillator_fetch_host_sites"
    belongs_to :profile, class_name: "Distillator::FetchHostProfile"
    belongs_to :website
  end
end
