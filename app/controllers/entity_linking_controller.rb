class EntityLinkingController < ApplicationController
  def index
    @website = Website.find(params[:website_id])
    @report = Health::EntityBacklog.call(website: @website)
    respond_to do |format|
      format.html
      format.json { render json: @report }
    end
  end
end
