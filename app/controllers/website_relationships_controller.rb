# frozen_string_literal: true

class WebsiteRelationshipsController < ApplicationController
  def show
    @website = Website.find(params[:id])
    @map = Distillator::WebsiteRelationships.new(@website, routes: helpers).call(
      type: params[:focus].presence || "website", id: params[:focus_id])
    response.headers["Cache-Control"] = "no-store"
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue ArgumentError
    head :bad_request
  end
end
