class EntityLinkingController < ApplicationController
  before_action :set_website

  def index
    @report = Health::EntityBacklog.call(website: @website)
    respond_to do |format|
      format.html
      format.json { render json: @report }
    end
  end

  def places
    @quality = Health::PlaceQuality.call
    respond_to do |format|
      format.html
      format.json { render json: @quality }
    end
  end

  def search
    @property = params[:property]
    return head :bad_request unless Health::EntityBacklog::PROPERTIES.include?(@property)

    @classes = @property == "Location" ? ["Place"] : %w[Person Organization]
    @entity_class = params[:entity_class].presence || @classes.first
    @provider = params[:provider].presence || "Footlight"
    @query = params[:query].to_s.strip
    @city = params.key?(:city) ? params[:city].to_s.strip : (@entity_class == "Place" ? @website.city.to_s : "")
    @province = params.key?(:province) ? params[:province].to_s.strip : (@entity_class == "Place" ? @website.province.to_s : "")
    return head :bad_request unless @classes.include?(@entity_class) && EntityLinking::Search::PROVIDERS.include?(@provider) &&
      @query.length <= 200 && @city.length <= 100 && @province.length <= 100

    if params[:search] == "1"
      if @query.length < 2
        @error = "Enter at least two characters."
      else
        @result = EntityLinking::Search.call(provider: @provider, entity_class: @entity_class, query: @query,
          city: @city, province: @province, artsdata_url: helpers.artsdata_recon_url)
      end
    end
  end

  private

  def set_website
    @website = Website.find(params[:website_id])
  end
end
