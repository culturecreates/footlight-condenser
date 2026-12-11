# frozen_string_literal: true

require 'net/http'

module EntityLinking
  # Transient operator assistance only. Never writes cache, Statements or RDF.
  # Only place_id may cross the provider-content persistence boundary.
  class GooglePlaces
    HOST = 'places.googleapis.com'
    AUTOCOMPLETE_MASK = 'suggestions.placePrediction.placeId,suggestions.placePrediction.text.text'.freeze
    DETAILS_MASK = 'id,displayName,addressComponents,formattedAddress,location,types,googleMapsUri,attributions'.freeze
    ID = /\A[A-Za-z0-9_-]{1,255}\z/
    TOKEN = /\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i

    def initialize(key: ENV['GOOGLE_PLACES_API_KEY'].presence || ENV['GOOGLE_MAPS_API'])
      @key = key
    end

    def configured?
      @key.present?
    end

    def autocomplete(input:, session_token:, city: '', province: '', bias: nil, language: 'fr')
      validate_session!(session_token)
      raise ArgumentError unless input.is_a?(String) && input.strip.length.between?(2, 200) &&
        [city, province].all? { |part| part.is_a?(String) && part.length <= 100 } && %w[fr en].include?(language)
      body = { input: [input.strip, city.strip, province.strip].compact_blank.join(', '), sessionToken: session_token, languageCode: language }
      body[:locationBias] = location_bias(bias) if bias
      response = request(:post, '/v1/places:autocomplete', AUTOCOMPLETE_MASK, body: body)
      return response unless response[:status] == 'completed'
      suggestions = response[:payload].fetch('suggestions', [])
      raise TypeError unless suggestions.is_a?(Array)
      candidates = suggestions.map do |suggestion|
        prediction = suggestion.fetch('placePrediction')
        id, text = prediction.fetch('placeId'), prediction.fetch('text').fetch('text')
        raise TypeError unless id.is_a?(String) && ID.match?(id) && text.is_a?(String) && text.present?
        { place_id: id, text: text }
      end.uniq { |candidate| candidate[:place_id] }
      { status: 'completed', candidates: candidates, provenance: 'google_places_transient', attribution: 'Google Maps' }
    rescue StandardError => error
      Rails.logger.warn(event: 'entity_linking.google_response_failed', error_class: error.class.name)
      { status: 'failed', candidates: [] }
    end

    def details(place_id:, session_token:, proposed_name: '', language: 'fr')
      validate_session!(session_token)
      raise ArgumentError unless place_id.is_a?(String) && ID.match?(place_id) && %w[fr en].include?(language)
      response = request(:get, "/v1/places/#{place_id}", DETAILS_MASK, query: { sessionToken: session_token, languageCode: language })
      return response unless response[:status] == 'completed'
      place = response[:payload]
      raise TypeError unless place['id'] == place_id
      components = place.fetch('addressComponents', [])
      raise TypeError unless components.is_a?(Array) && components.all? { |part| part.is_a?(Hash) && part['types'].is_a?(Array) }
      component = ->(type) { part = components.find { |entry| entry['types'].include?(type) }; part && (part['shortText'].presence || part['longText']) }
      street = [component.call('street_number'), component.call('route')].compact_blank.join(' ')
      address = { street_address: street, postal_code: component.call('postal_code'),
        locality: component.call('locality').presence || component.call('administrative_area_level_3'),
        region: component.call('administrative_area_level_1'), country: component.call('country') }
      formatted = place['formattedAddress']
      raise TypeError unless formatted.nil? || formatted.is_a?(String)
      raw_name = proposed_name.to_s.strip
      inappropriate = raw_name.match?(/\A\d+[A-Za-z]?\z/) || components.any? { |part| (part['shortText'].presence || part['longText']).to_s.casecmp?(raw_name) }
      suggested = inappropriate && formatted.present? ? formatted : raw_name.presence || place.dig('displayName', 'text')
      location = place['location']
      if location
        raise TypeError unless location.is_a?(Hash) && coordinate?(location['latitude'], -90, 90) && coordinate?(location['longitude'], -180, 180)
      end
      attributions = place.fetch('attributions', [])
      raise TypeError unless attributions.is_a?(Array) && attributions.all? { |item| item.is_a?(Hash) }
      { status: 'completed', place_id: place_id, suggested_name: suggested, formatted_address: formatted, address: address,
        location: location, google_maps_uri: place['googleMapsUri'], attributions: attributions,
        provenance: 'google_places_transient', persistable: { google_place_id: place_id },
        incomplete: address.values.any?(&:blank?) || location.nil?, attribution: 'Google Maps' }
    rescue StandardError => error
      Rails.logger.warn(event: 'entity_linking.google_response_failed', error_class: error.class.name)
      { status: 'failed' }
    end

    private

    def validate_session!(token)
      raise ArgumentError unless token.is_a?(String) && TOKEN.match?(token)
    end

    def coordinate?(value, minimum, maximum)
      value.is_a?(Numeric) && value.finite? && value.between?(minimum, maximum)
    end

    def location_bias(bias)
      latitude, longitude, radius = bias.values_at(:latitude, :longitude, :radius)
      raise ArgumentError unless coordinate?(latitude, -90, 90) && coordinate?(longitude, -180, 180) && coordinate?(radius, 0, 50_000) && radius.positive?
      { circle: { center: { latitude: latitude, longitude: longitude }, radius: radius } }
    end

    def request(method, path, mask, body: nil, query: nil)
      return { status: 'not_configured' } if @key.blank?
      uri = URI::HTTPS.build(host: HOST, path: path, query: query && URI.encode_www_form(query))
      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.use_ssl = true
      http.open_timeout = 4
      http.read_timeout = 8
      request = (method == :post ? Net::HTTP::Post : Net::HTTP::Get).new(uri)
      request['X-Goog-Api-Key'] = @key
      request['X-Goog-FieldMask'] = mask
      request['Content-Type'] = 'application/json'
      request.body = JSON.generate(body) if body
      # Net::HTTP does not follow redirects; never forward credentials elsewhere.
      response = http.request(request)
      raise TypeError unless response.code.to_i == 200
      payload = JSON.parse(response.body)
      raise TypeError unless payload.is_a?(Hash)
      { status: 'completed', payload: payload }
    rescue StandardError => error
      Rails.logger.warn(event: 'entity_linking.google_request_failed', error_class: error.class.name)
      { status: 'failed' }
    end
  end
end
