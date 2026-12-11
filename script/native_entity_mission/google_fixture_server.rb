# Explicit fixture-only Puma preload; never use as an application initializer.
raise 'Isolated fixture environment required' unless ENV['RAILS_ENV'] == 'development' && ENV['FOOTLIGHT_CONDENSER_DB_DEV'] == 'footlight_condenser_native_mission_work'
require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
module MissionGoogleListener
  def new(*args, **kwargs, &block)
    if self == TCPServer && args[0] == '127.0.0.1' && args[1].to_i == 3194
      return Class.instance_method(:new).bind_call(self, *args, **kwargs, &block)
    end
    super
  end
end
TCPSocket.singleton_class.prepend(MissionGoogleListener)
require_relative '../../config/environment'
raise 'Read-only session required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only') == 'on'
module MissionSyntheticGoogleTransport
  private
  def request(method, path, mask, **options)
    if method == :post
      { status: 'completed', payload: { 'suggestions' => [{ 'placePrediction' => { 'placeId' => 'synthetic-venue', 'text' => { 'text' => 'Synthetic venue suggestion' } } }] } }
    else
      { status: 'completed', payload: { 'id' => 'synthetic-venue', 'displayName' => { 'text' => 'Synthetic venue' },
        'formattedAddress' => '1 Synthetic Street', 'addressComponents' => [], 'attributions' => [] } }
    end
  end
end
EntityLinking::GooglePlaces.prepend(MissionSyntheticGoogleTransport)
