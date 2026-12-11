# Explicit isolated operations QA Puma preload, never an application initializer.
raise 'Disposable operations QA required' unless ENV['RAILS_ENV'] == 'development' && ENV['FOOTLIGHT_CONDENSER_DB_DEV'] == 'footlight_condenser_native_operations_qa'
require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
module MissionOperationsListener
  def new(*args, **kwargs, &block)
    if self == TCPServer && args[0] == '127.0.0.1' && args[1].to_i == 3195
      return Class.instance_method(:new).bind_call(self, *args, **kwargs, &block)
    end
    super
  end
end
TCPSocket.singleton_class.prepend(MissionOperationsListener)
require_relative '../../config/environment'
raise 'Wrong database' unless ActiveRecord::Base.connection.select_value('SELECT current_database()') == 'footlight_condenser_native_operations_qa'
raise 'Schedules must be quarantined' if Website.where.not(schedule_every_days: nil).or(Website.where.not(schedule_time: nil)).or(Website.where(monitorable: true)).exists?
ActiveJob::Base.queue_adapter = :test
