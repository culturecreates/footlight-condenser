require 'test_helper'

class EntityLinkingGoogleControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    @old_google_policy = %w[GOOGLE_PLACES_TERMS_URL GOOGLE_PLACES_PRIVACY_URL].to_h { |key| [key, ENV[key]] }
    @old_google_policy.each_key { |key| ENV[key] = "https://example.org/#{key.downcase}" }
    EntityLinking::GooglePlaces.any_instance.stubs(:configured?).returns(true)
  end
  teardown { @old_google_policy.each { |key, value| value ? ENV[key] = value : ENV.delete(key) } }

  test 'autocomplete session membership and one-time Details consume no persistent provider metadata' do
    tokens = []
    EntityLinking::GooglePlaces.any_instance.expects(:autocomplete).twice.with do |**options|
      tokens << options.fetch(:session_token)
      true
    end.returns(status: 'completed', candidates: [{ place_id: 'synthetic-id', text: 'Transient Google name' }])
    before = [Statement.count, Webpage.count, Source.count]
    2.times do
      post google_website_entity_linking_path(@site), params: { google_query: 'Central' }
      assert_response :success
      assert_equal 'no-store', response.headers['Cache-Control']
      assert_select '[translate=no]', text: 'Google Maps'
    end
    assert_equal tokens.first, tokens.last
    post google_website_entity_linking_path(@site), params: { google_query: 'Central', place_id: 'not-returned' }
    assert_response :conflict
    EntityLinking::GooglePlaces.any_instance.expects(:details).with(place_id: 'synthetic-id', session_token: tokens.first,
      proposed_name: 'Central', language: 'fr').returns(status: 'failed')
    post google_website_entity_linking_path(@site), params: { google_query: 'Central', place_id: 'synthetic-id' }
    assert_response :success
    assert_match 'this session has ended', response.body
    post google_website_entity_linking_path(@site), params: { google_query: 'Central', place_id: 'synthetic-id' }
    assert_response :conflict
    assert_equal before, [Statement.count, Webpage.count, Source.count]
  end

  test 'expiry restart and missing policy configuration do not reuse prior sessions' do
    tokens = []
    EntityLinking::GooglePlaces.any_instance.expects(:autocomplete).times(3).with do |**options|
      tokens << options[:session_token]
      true
    end.returns(status: 'completed', candidates: [])
    post google_website_entity_linking_path(@site), params: { google_query: 'Central' }
    travel 16.minutes
    post google_website_entity_linking_path(@site), params: { google_query: 'Central' }
    get google_website_entity_linking_path(@site)
    post google_website_entity_linking_path(@site), params: { google_query: 'Central' }
    assert_equal 3, tokens.uniq.size
    ENV.delete('GOOGLE_PLACES_PRIVACY_URL')
    get google_website_entity_linking_path(@site)
    assert_response :success
    assert_match 'Google assistance is unavailable', response.body
  end
end
