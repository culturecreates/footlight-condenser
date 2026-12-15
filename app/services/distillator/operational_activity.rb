module Distillator
  # Activity is independent of transition mode, schedule configuration and
  # Health cohort. Explicit internal work is not a scheduled publication cycle.
  module OperationalActivity
    TransitionBusy = Class.new(StandardError)

    def self.scheduled_allowed?(website)
      website.operational_status == "active" && website.test_copy_of_website_id.nil?
    end

    # Normal Website updates already run in an ActiveRecord transaction. Lock
    # the row before inspecting cycles so schedule! cannot admit a new cycle
    # using the old activity state while the transition is being committed.
    def self.retire_on_transition!(website)
      previous = Website.where(id: website.id).lock.pick(:operational_status)
      return if previous == website.operational_status

      RefreshCycle.where(website_id: website.id, status: RefreshCycle::OPEN).order(:id).each do |cycle|
        cycle.retire_for_activity_change!(from: previous, to: website.operational_status)
      end
      Preprocessing::Activity.retire_on_transition!(website, from: previous, to: website.operational_status)
    end
  end
end
