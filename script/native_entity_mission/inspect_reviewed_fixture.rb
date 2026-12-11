require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
require_relative '../../config/environment'
raise 'Disposable operations target required' unless ActiveRecord::Base.connection.select_value('SELECT current_database()') == 'footlight_condenser_native_operations_qa'
info = JSON.parse(File.read(ENV.fetch('MISSION_FIXTURE_INFO')))
ActiveRecord::Base.transaction do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  row = Statement.includes(:webpage, source: :property).find(info.fetch('statement_id'))
  raise 'Controlled fixture required' unless row.webpage.url == 'https://publisher.example/mission-native-event'
  state = EntityLinking::LinkEdit.send(:state, row)
  plan = []
  EntityReviewOperation.where(statement_id: row.id, kind: %w[add_link remove_link]).order(id: :desc).each do |operation|
    next unless state == operation.after_state
    plan << operation.id
    state = operation.before_state
  end
  puts JSON.generate(info.merge('recovery_undo_ids' => plan))
end
