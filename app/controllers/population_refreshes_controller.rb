# frozen_string_literal: true

class PopulationRefreshesController < ApplicationController
  def show
    @population = Distillator::PopulationRefresh.preview
    response.headers["Cache-Control"] = "no-store"
    respond_to do |format|
      format.html
      format.json { render json: { rows: @population, publication_authorized: false } }
    end
  end

  def create
    response.headers["Cache-Control"] = "no-store"
    raise Distillator::PopulationRefresh::ScopeChanged, "Explicit confirmation is required." unless params[:confirm_refresh_only] == "1"
    @result = Distillator::PopulationRefresh.call(website_ids: params[:website_ids], root_url: root_url)
    respond_to do |format|
      format.html { render :show, status: :accepted }
      format.json { render json: @result, status: :accepted }
    end
  rescue Distillator::PopulationRefresh::ScopeChanged => error
    @population = Distillator::PopulationRefresh.preview
    @scope_error = error.message
    respond_to do |format|
      format.html { render :show, status: :conflict }
      format.json { render json: { error: @scope_error, rows: @population }, status: :conflict }
    end
  end
end
