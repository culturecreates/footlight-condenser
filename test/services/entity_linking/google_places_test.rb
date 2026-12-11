require 'test_helper'

class EntityLinking::GooglePlacesTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  TOKEN = '12345678-1234-4123-8123-123456789abc'
  setup { @client = EntityLinking::GooglePlaces.new(key: 'test-secret-never-log') }

  def response(payload, code: 200)
    Struct.new(:code, :body).new(code.to_s, payload.is_a?(String) ? payload : JSON.generate(payload))
  end

  def details_payload
    { 'id' => 'synthetic-id', 'displayName' => { 'text' => 'Synthetic venue' },
      'formattedAddress' => '4145 Av. Beaconsfield, Montréal, QC H4A 2H4, Canada',
      'addressComponents' => [
        ['street_number', '4145', '4145'], ['route', 'Av. Beaconsfield', 'Avenue Beaconsfield'],
        ['locality', 'Montréal', 'Montréal'], ['administrative_area_level_3', 'Locality fallback', 'Locality fallback'],
        ['administrative_area_level_1', 'QC', 'Québec'], ['country', 'CA', 'Canada'], ['postal_code', 'H4A 2H4', 'H4A 2H4']
      ].map { |type, short, long| { 'types' => [type], 'shortText' => short, 'longText' => long } },
      'location' => { 'latitude' => 45.469074, 'longitude' => -73.6258608 },
      'attributions' => [{ 'provider' => 'Synthetic attribution', 'providerUri' => 'https://example.org/attribution' }] }
  end

  test 'autocomplete uses one session, explicit mask, header key and bias without a restriction' do
    Net::HTTP.any_instance.expects(:request).with do |request|
      body = JSON.parse(request.body)
      assert_equal TOKEN, body.fetch('sessionToken')
      assert_equal 'Central, Montréal, QC', body.fetch('input')
      assert_equal 10_000, body.dig('locationBias', 'circle', 'radius')
      refute body.key?('locationRestriction')
      refute body.key?('includedRegionCodes')
      assert_equal EntityLinking::GooglePlaces::AUTOCOMPLETE_MASK, request['X-Goog-FieldMask']
      assert_equal 'test-secret-never-log', request['X-Goog-Api-Key']
      refute_includes request.path, 'test-secret'
      true
    end.returns(response({ 'suggestions' => [{ 'placePrediction' => { 'placeId' => 'synthetic-id', 'text' => { 'text' => 'Central' } } }] }))
    result = @client.autocomplete(input: 'Central', city: 'Montréal', province: 'QC', session_token: TOKEN,
      bias: { latitude: 45.5, longitude: -73.5, radius: 10_000 })
    assert_equal [{ place_id: 'synthetic-id', text: 'Central' }], result[:candidates]
    assert_equal 'google_places_transient', result[:provenance]
  end

  test 'recovers Console address normalization and transient inappropriate-name correction' do
    Net::HTTP.any_instance.expects(:request).with do |request|
      assert_equal EntityLinking::GooglePlaces::DETAILS_MASK, request['X-Goog-FieldMask']
      assert_includes request.path, "sessionToken=#{TOKEN}"
      refute_includes request.path, 'test-secret'
      true
    end.returns(response(details_payload))
    result = @client.details(place_id: 'synthetic-id', session_token: TOKEN, proposed_name: '4145')
    assert_equal ['4145 Av. Beaconsfield', 'H4A 2H4', 'Montréal', 'QC', 'CA'], result[:address].values
    assert_equal details_payload['formattedAddress'], result[:suggested_name]
    assert_in_delta 45.469074, result[:location]['latitude']
    assert_in_delta(-73.6258608, result[:location]['longitude'])
    assert_equal({ google_place_id: 'synthetic-id' }, result[:persistable])
    refute result[:incomplete]
    assert_equal 'Synthetic attribution', result[:attributions].first['provider']
  end

  test 'missing street number and locality use Console fallbacks without manufacturing values' do
    payload = details_payload
    payload['addressComponents'].reject! { |part| (part['types'] & %w[street_number locality]).any? }
    Net::HTTP.any_instance.expects(:request).returns(response(payload))
    result = @client.details(place_id: 'synthetic-id', session_token: TOKEN, proposed_name: 'Independently entered name')
    assert_equal 'Av. Beaconsfield', result[:address][:street_address]
    assert_equal 'Locality fallback', result[:address][:locality]
    assert_equal 'Independently entered name', result[:suggested_name]
  end

  test 'provider errors malformed bodies and incomplete results are distinct from empty search' do
    [response({}, code: 429), response('not json'), response({ 'suggestions' => 'broken' })].each do |reply|
      Net::HTTP.any_instance.expects(:request).returns(reply)
      assert_equal 'failed', @client.autocomplete(input: 'Venue', session_token: TOKEN)[:status]
    end
    Net::HTTP.any_instance.expects(:request).returns(response({}))
    assert_equal [], @client.autocomplete(input: 'Venue', session_token: TOKEN)[:candidates]
    Net::HTTP.any_instance.expects(:request).returns(response({ 'id' => 'synthetic-id' }))
    result = @client.details(place_id: 'synthetic-id', session_token: TOKEN)
    assert_equal 'completed', result[:status]
    assert result[:incomplete]
    assert_nil result[:location]
  end

  test 'timeouts do not log credentials request URLs or provider bodies' do
    Net::HTTP.any_instance.expects(:request).raises(Net::ReadTimeout, 'test-secret-never-log raw body')
    Rails.logger.expects(:warn).with(event: 'entity_linking.google_request_failed', error_class: 'Net::ReadTimeout')
    assert_equal 'failed', @client.autocomplete(input: 'Venue', session_token: TOKEN)[:status]
  end

  test 'invalid identifiers sessions and bias fail before any request and absent credentials are explicit' do
    Net::HTTP.any_instance.expects(:request).never
    assert_equal 'failed', @client.details(place_id: '../outside', session_token: TOKEN)[:status]
    assert_equal 'failed', @client.autocomplete(input: 'Venue', session_token: 'reused')[:status]
    assert_equal 'failed', @client.autocomplete(input: 'Venue', session_token: TOKEN, bias: { latitude: 100, longitude: 0, radius: 1 })[:status]
    assert_equal 'not_configured', EntityLinking::GooglePlaces.new(key: nil).autocomplete(input: 'Venue', session_token: TOKEN)[:status]
  end
end
