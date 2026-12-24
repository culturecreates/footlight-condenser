# frozen_string_literal: true

# Stage two of an explicit internal refresh. The root and every accepted
# descendant belong to the same cycle, never to a publication obligation.
class RefreshOnlyWebpagesJob < ApplicationJob
  queue_as :default

  def perform(cycle_id)
    cycle = Distillator::RefreshCycle.find(cycle_id)
    unless refresh_cycle_id == cycle.id && cycle.refresh_only? && cycle.refresh_stage == "webpages"
      raise Distillator::RefreshCycle::RefreshFailed, "Invalid refresh-only webpage stage"
    end

    # Reuse exact, tracked one-argument webpage reservations from discovery or
    # a partially queued previous attempt. Their own task outcomes still gate
    # completion; failed reservations require explicit recovery.
    reserved = cycle.tasks.where(job_class: "RefreshWebpageJob").pluck(:job_payload).filter_map do |payload|
      arguments = payload["arguments"]
      arguments.first if arguments.is_a?(Array) && arguments.one? && arguments.first.is_a?(Integer)
    end.to_set
    pages = cycle.website.webpages.not_superseded.without_old_event_pages
      .where.not(rdfs_class_id: RdfsClass.where(name: "ResourceList").select(:id))
    collections = Distillator::VirtualDocumentScheduling.registered_collections_for(cycle.website_id)
    pages.find_each do |page|
      next if reserved.include?(page.id) || Distillator::VirtualDocumentScheduling.member_for(page, collections: collections)
      job = RefreshWebpageJob.new(page.id)
      job.refresh_cycle_id = cycle.id
      task = Distillator::RefreshTask.register!(job)
      begin
        raise Distillator::RefreshCycle::RefreshFailed, "Queue did not accept webpage work" unless job.enqueue
      rescue StandardError => error
        task.finish!("failed", error: error)
        raise
      end
    end
  end
end
