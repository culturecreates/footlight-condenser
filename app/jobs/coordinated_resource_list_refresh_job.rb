# frozen_string_literal: true

class CoordinatedResourceListRefreshJob < ApplicationJob
  queue_as :default

  def perform(website_id, schedule_stamp = nil, reconcile_run_id = nil)
    website = Website.find_by(id: website_id)
    result = ResourceLists::CoordinatedRefresh.call(website: website, scheduled_at: schedule_stamp && Time.iso8601(schedule_stamp), reconcile_run_id: reconcile_run_id) if
      website&.coordinated_resource_list_refresh?
    raise Distillator::Pacing::Context.current.deferral if Distillator::Pacing::Context.current&.deferral
    if refresh_cycle_id && result&.status == "failed"
      raise Distillator::RefreshCycle::RefreshFailed, "Coordinated ResourceList refresh failed; acquired webpages and evidence retained"
    end
    if (reconcile_run_id || refresh_cycle_id) && website&.coordinated_resource_list_refresh? && result.nil?
      self.class.set(wait: 5.seconds).perform_later(website_id, schedule_stamp, reconcile_run_id)
    end
  end
end
