module EntityLinking
  class PlacesController < ApplicationController
    before_action { @website = Website.find(params[:website_id]) }

    def new
      @query = params[:query].to_s.strip
      return if @query.blank?
      return head :bad_request unless @query.length.between?(2, 200)
      @result = Search.call(provider: 'Footlight', entity_class: 'Place', query: @query,
        city: @website.city.to_s, province: @website.province.to_s, artsdata_url: helpers.artsdata_recon_url)
      if @result[:status] == 'completed'
        @search_proof = verifier.generate({ 'website_id' => @website.id, 'name' => @query }, expires_in: 15.minutes, purpose: 'native_place_search')
        @request_key = SecureRandom.uuid
      end
    end

    def create
      fields = params.require(:fields).permit(*PlaceWriter::FIELDS.keys).to_h
      proof = verifier.verified(params[:search_proof], purpose: 'native_place_search')
      return render plain: 'Search evidence expired or changed; search again before creating.', status: :conflict unless
        proof && proof['website_id'] == @website.id && proof['name'] == fields['Name'] && params[:reviewed_existing] == '1'
      receipt = PlaceWriter.create(website: @website, request_key: params[:request_key], fields: fields,
        metadata_source: params[:metadata_source], independent_verified: params[:independent_verified] == '1',
        allow_incomplete: params[:allow_incomplete] == '1', google_place_id: params[:google_place_id].presence)
      redirect_to show_resources_path(rdf_uri: receipt.resource_uri), status: :see_other,
        notice: receipt.details['reused_identifier'] ? 'Existing Place reused; its metadata was preserved.' : 'Reviewed Place created. Event links have not been changed.'
    rescue ArgumentError, PlaceWriter::Conflict, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => error
      # Do not render user/provider payloads or record-inspect validation details.
      render plain: error.is_a?(PlaceWriter::Conflict) || error.is_a?(ArgumentError) ? error.message : 'Place was not created; check configuration and retry with the same request key.', status: :unprocessable_entity
    end

    private

    def verifier = Rails.application.message_verifier('native_place_search')
  end
end
