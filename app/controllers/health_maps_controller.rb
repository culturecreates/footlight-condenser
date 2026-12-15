# frozen_string_literal: true

class HealthMapsController < ApplicationController
  def show
    @website = Website.find(params[:website_id])
    @assessment = Health::Assessment.routine(website: @website)
    @map = Health::ActionMap.new(website: @website, assessment: @assessment, routes: helpers, focus: params[:focus])
    @open_cycle = @website.refresh_cycles.where(status: Distillator::RefreshCycle::OPEN).exists?
    response.headers["Cache-Control"] = "no-store"
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue ArgumentError
    head :bad_request
  end
end
