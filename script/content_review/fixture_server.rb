# Local real-snapshot browser fixture only, never an operational server.
require_relative '../../config/environment'
raise 'Disposable content-review server required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
require 'webmock'
require 'puma'
WebMock.enable!
WebMock.disable_net_connect!(allow_localhost: false)
ApplicationController.allow_forgery_protection = true
ApplicationController.forgery_protection_origin_check = true
server = Puma::Server.new(Rails.application)
server.add_tcp_listener('127.0.0.1', Integer(ENV.fetch('EVENT_REVIEW_PORT', '4310')))
Signal.trap('TERM') { server.stop }
server.run.join
