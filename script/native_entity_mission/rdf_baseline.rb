# Offline, read-only, current-generator versus frozen published output.
require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
require_relative '../../config/environment'
require_relative '../support/bilingual_acceptance/generation'
require_relative '../support/bilingual_acceptance/graph'
require 'fileutils'
raise 'Disposable target required' unless ActiveRecord::Base.connection.select_value('SELECT current_database()') == 'footlight_condenser_native_mission_work'
raise 'Read-only session required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only') == 'on'
ActiveRecord::Base.logger=nil
Rails.logger.level=Logger::FATAL
ActiveJob::Base.queue_adapter=:test
File.umask(0o077)
out=ENV.fetch('MISSION_PRIVATE_OUTPUT')
raise 'Preserve previous evidence' if File.exist?(out)
FileUtils.mkdir_p(out,mode:0o700)
report={source: ENV.fetch('MISSION_SOURCE'), reference_time: Time.current.iso8601, sites: {}}
%w[placedesarts-com amphitheatrecogeco-com].each do |seed|
  ids=EventsController.new.publishable_events(seed).map(&:to_s).sort
  result=BilingualAcceptance::Generation.call(ids)
  frozen=JSON.parse(File.read(File.expand_path("../../../upload/#{seed}.json",__dir__)))
  expected=BilingualAcceptance::Graph.new(nodes:frozen,site:seed)
  actual=BilingualAcceptance::Graph.new(nodes:result.fetch(:nodes),site:seed)
  diff=expected.compare(actual)
  File.write(File.join(out,"#{seed}-private.json"),JSON.generate(nodes:result[:nodes],failures:result[:failures],diff:diff))
  report[:sites][seed]={selected_identities:ids.size,generated_roots:actual.roots.size,frozen_roots:expected.roots.size,
    export_failures:result[:failures].size,whole_export_complete:result[:failures].empty?,comparison:diff['status'],
    missing_roots:diff['missing_roots'].size,extra_roots:diff['extra_roots'].size,
    missing_triples:diff['missing'].size,extra_triples:diff['extra'].size,
    canonical_actual_sha256:Digest::SHA256.hexdigest(actual.canonical),canonical_frozen_sha256:Digest::SHA256.hexdigest(expected.canonical)}
end
report[:network_attempts]=BilingualAcceptance::NetworkGuard.attempts
puts JSON.pretty_generate(report)
