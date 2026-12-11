class EntityLinkingController < ApplicationController
  before_action :set_website

  def index
    @report = Health::EntityBacklog.call(website: @website)
    @location_name = params[:location_name].to_s
    respond_to do |format|
      format.html
      format.json { render json: @report }
    end
  end

  def google
    response.set_header('Cache-Control', 'no-store')
    response.set_header('Referrer-Policy', 'same-origin')
    @google = EntityLinking::GooglePlaces.new
    @terms_url = google_policy_url('GOOGLE_PLACES_TERMS_URL')
    @privacy_url = google_policy_url('GOOGLE_PLACES_PRIVACY_URL')
    @available = @google.configured? && @terms_url.present? && @privacy_url.present?
    @query = params[:google_query].to_s.strip
    @city = params.key?(:city) ? params[:city].to_s.strip : @website.city.to_s
    @province = params.key?(:province) ? params[:province].to_s.strip : @website.province.to_s
    if request.get?
      session.delete(:google_places_search)
      return
    end
    return unless @available
    return head :bad_request unless @query.length <= 200 && @city.length <= 100 && @province.length <= 100
    existing = session[:google_places_search]
    existing = nil unless existing && existing['website_id'] == @website.id && existing['expires_at'].to_i > Time.current.to_i
    if params[:place_id].present?
      return head :conflict unless existing && existing['place_ids'].include?(params[:place_id])
      # Consume before Details, including failures; retries start a fresh session.
      session.delete(:google_places_search)
      @details = @google.details(place_id: params[:place_id], session_token: existing.fetch('token'), proposed_name: @query,
        language: @website.default_language.in?(%w[fr en]) ? @website.default_language : 'fr')
    else
      token = existing&.fetch('token') || SecureRandom.uuid
      @result = @google.autocomplete(input: @query, session_token: token, city: @city, province: @province,
        bias: google_bias, language: @website.default_language.in?(%w[fr en]) ? @website.default_language : 'fr')
      session[:google_places_search] = { 'website_id' => @website.id, 'token' => token, 'expires_at' => 15.minutes.from_now.to_i,
        'place_ids' => @result.fetch(:candidates, []).pluck(:place_id) }
    end
  rescue ArgumentError
    @result = { status: 'failed', candidates: [] }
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

    if params[:statement_id].present?
      @statement = Statement.includes(:webpage, source: :property).find(params[:statement_id])
      EntityLinking::LinkEdit.eligible!(@statement, @website)
      return head :bad_request unless @statement.source.property.label == @property
      @statement_version = EntityLinking::LinkEdit.version(@statement)
    end
    if params[:search] == "1"
      if @query.length < 2
        @error = "Enter at least two characters."
      else
        @result = EntityLinking::Search.call(provider: @provider, entity_class: @entity_class, query: @query,
          city: @city, province: @province, artsdata_url: helpers.artsdata_recon_url)
      end
    end
  rescue EntityLinking::LinkEdit::Conflict
    render plain: 'Target Statement ownership requires review before linking.', status: :conflict
  end

  private

  def google_policy_url(key)
    value = ENV[key].to_s
    uri = URI.parse(value)
    value if uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil?
  rescue URI::InvalidURIError
    nil
  end

  def google_bias
    values = params.permit(:bias_latitude, :bias_longitude, :bias_radius).to_h
    return nil if values.values.all?(&:blank?)
    { latitude: Float(values.fetch('bias_latitude')), longitude: Float(values.fetch('bias_longitude')),
      radius: Float(values.fetch('bias_radius')) }
  rescue KeyError, TypeError
    raise ArgumentError
  end

  def set_website
    @website = Website.find(params[:website_id])
  end
end
