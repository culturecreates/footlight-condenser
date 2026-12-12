require_relative '../../config/environment'
raise 'Disposable fixture server only' unless Rails.env.test? &&
  ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_event_review_ui_test'
require 'webmock'
require 'puma'
WebMock.enable!
WebMock.disable_net_connect!(allow_localhost: false)
# Exercise browser token verification even though the disposable server uses
# Rails' test environment. Ordinary controller tests retain their normal setup.
ApplicationController.allow_forgery_protection = true
ApplicationController.forgery_protection_origin_check = true
Rails.application.env_config['action_dispatch.show_exceptions'] = :all
server = Puma::Server.new(Rails.application)
server.add_tcp_listener('127.0.0.1', Integer(ENV.fetch('EVENT_REVIEW_PORT', '4310')))
Signal.trap('TERM') { server.stop }
server.run.join
