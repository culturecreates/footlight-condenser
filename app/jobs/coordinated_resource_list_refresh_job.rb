# frozen_string_literal: true

class CoordinatedResourceListRefreshJob < ApplicationJob
  queue_as :default

  def perform(website_id, schedule_stamp = nil)
    website = Website.find_by(id: website_id)
    ResourceLists::CoordinatedRefresh.call(website: website, scheduled_at: schedule_stamp && Time.iso8601(schedule_stamp)) if
      website&.coordinated_resource_list_refresh?
  end
end
