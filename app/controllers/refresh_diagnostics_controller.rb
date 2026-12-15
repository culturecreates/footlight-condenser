# frozen_string_literal: true

class RefreshDiagnosticsController < ApplicationController
  PAGE_SIZE = 100
  PAGE_JOBS = %w[RefreshWebpageJob AddWebpagesJob].freeze

  def show
    @website = Website.find(params[:website_id])
    @observation = Health::RefreshObservation.call(website: @website)
    @schedule = Health::ScheduleObservation.call(website: @website)
    @recent_cycles = @website.refresh_cycles.order(id: :desc).limit(20)
    cycle_id = params[:cycle_id].presence || @observation[:cycle_id]
    @cycle = @website.refresh_cycles.find(cycle_id) if cycle_id
    response.headers["Cache-Control"] = "no-store"
    return unless @cycle

    @counts = @cycle.tasks.group(:status).count
    @task_count = @counts.values.sum
    @page = params[:page].to_i.clamp(1, [(@task_count.to_f / PAGE_SIZE).ceil, 1].max)
    @last_page = [(@task_count.to_f / PAGE_SIZE).ceil, 1].max
    @tasks = @cycle.tasks.order(Arel.sql("CASE status WHEN 'failed' THEN 0 WHEN 'completed_with_issues' THEN 1 WHEN 'deferred' THEN 2 WHEN 'running' THEN 3 WHEN 'queued' THEN 4 ELSE 5 END"), :id)
      .offset((@page - 1) * PAGE_SIZE).limit(PAGE_SIZE).to_a
    @task_pages = resolve_pages(@tasks)
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  private

  # Never deserialize or execute a stored job. Only resolve the known first
  # argument of these two jobs against owned webpages or linked discovery lists.
  def resolve_pages(tasks)
    identifiers = tasks.filter_map do |task|
      next unless PAGE_JOBS.include?(task.job_class)
      value = Array(task.job_payload["arguments"]).first
      [task.id, value] if value.is_a?(Integer) || value.is_a?(String)
    end.to_h
    ids = identifiers.values.grep(Integer)
    urls = identifiers.values.grep(String)
    scope = Webpage.where(website_id: @website.id).or(Webpage.where(id: Distillator::TransitionEventInventory.list_pages(@website.id).select(:id)))
    # Project plain evidence rows, not partial Webpage models: after_initialize
    # requires archive_date and must not run for this read-only lookup.
    pages = scope.where(id: ids).or(scope.where(url: urls)).pluck(:id, :url).map { |id, url| { id: id, url: url } }
    by_id = pages.index_by { |page| page[:id] }
    by_url = pages.group_by { |page| page[:url] }
    identifiers.transform_values do |value|
      value.is_a?(Integer) ? by_id[value] : (by_url[value]&.sole if by_url[value]&.one?)
    end
  end
end
