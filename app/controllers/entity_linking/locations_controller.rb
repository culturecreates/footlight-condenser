module EntityLinking
  class LocationsController < ApplicationController
    def create
      @website = Website.find(params[:website_id])
      @bulk_results = LocationRefresh.call(website: @website, statement_ids: params[:statement_ids],
        versions: params.permit(versions: {}).fetch(:versions, {}).to_h, request_key: params[:request_key])
      @report = Health::EntityBacklog.call(website: @website)
      @location_name = params[:location_name].to_s
      render 'entity_linking/index'
    rescue ArgumentError
      render plain: 'Select 1–50 Location Statements from fresh evidence.', status: :unprocessable_entity
    end
  end
end
