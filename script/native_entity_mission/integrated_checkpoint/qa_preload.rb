raise 'Explicit isolated QA only' unless ENV['RAILS_ENV']=='development' && ENV['FOOTLIGHT_CONDENSER_DB_DEV']=='footlight_condenser_native_operations_qa'
root='/tmp/footlight-integrated-acceptance'
require "#{root}/config/boot"
require "#{root}/script/support/bilingual_acceptance/network_guard"
BilingualAcceptance::NetworkGuard.install!
module IntegratedAcceptanceListener
 def new(*args, **kwargs, &block)
  return Class.instance_method(:new).bind_call(self,*args,**kwargs,&block) if self==TCPServer && args[0]=='127.0.0.1' && args[1].to_i==3195
  super
 end
end
TCPSocket.singleton_class.prepend(IntegratedAcceptanceListener)
require "#{root}/config/environment"
raise 'Wrong DB' unless ActiveRecord::Base.connection.select_value('SELECT current_database()')=='footlight_condenser_native_operations_qa'
raise 'Quarantine absent' if Website.where.not(schedule_every_days:nil).or(Website.where.not(schedule_time:nil)).or(Website.where(monitorable:true)).exists?
raise 'Fixture omission guard absent' unless ActiveRecord::Base.connection.select_value('SELECT count(*) FROM qa_fixture_omitted_events').to_i==569
ActiveJob::Base.queue_adapter=:test
ActionMailer::Base.delivery_method=:test
# Controlled transport deferral on one fixture only, never application policy.
module IntegratedDeferredFixture
 def refresh_statement_helper(row,*args,**kwargs)
  if row.webpage.url=='https://publisher.example/mission-g6/deferred'
   raise Distillator::Pacing::Deferred.new(reason:'isolated_fixture_cooldown',retry_at:1.minute.from_now)
  end
  super
 end
end
StatementsHelper.prepend(IntegratedDeferredFixture)
