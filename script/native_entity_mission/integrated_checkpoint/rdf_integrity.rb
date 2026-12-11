root='/tmp/footlight-integrated-acceptance'
require "#{root}/config/boot"
require "#{root}/script/support/bilingual_acceptance/network_guard"
BilingualAcceptance::NetworkGuard.install!
require "#{root}/config/environment"
require "#{root}/script/support/bilingual_acceptance/generation"
require "#{root}/script/support/bilingual_acceptance/graph"
raise 'Reduced operations target only' unless ActiveRecord::Base.connection.select_value('SELECT current_database()')=='footlight_condenser_native_operations_qa'
raise 'Read-only required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only')=='on'
ActiveRecord::Base.logger=Logger.new(File::NULL)
Rails.logger.level=Logger::FATAL
ActiveJob::Base.queue_adapter=:test
manifest=JSON.parse(File.read('/workspace/scratch/bdfe72e18079/runtime/native-reduced-qa/baseline.json'))
retained=manifest.fetch('retained_ids').fetch('webpages')
summary={source:'17e3cab5779ae1ac00d849fc8d51d483150cdedc',comparison:'Earlier actual snapshot RDF versus current exporter over retained original identities; frozen published discrepancies remain separate',sites:{}}
%w[placedesarts-com amphitheatrecogeco-com].each do |seed|
 known=Webpage.where(id:retained,website:Website.find_by!(seedurl:seed)).event_pages.distinct.pluck(:rdf_uri)
 selected=EventsController.new.publishable_events(seed).map(&:to_s).sort & known.sort
 generated=BilingualAcceptance::Generation.call(selected)
 previous=JSON.parse(File.read("/workspace/scratch/bdfe72e18079/runtime/native-mission-rdf-baseline/#{seed}-private.json"))
 old_graph=BilingualAcceptance::Graph.new(nodes:previous.fetch('nodes'),site:seed)
 new_graph=BilingualAcceptance::Graph.new(nodes:generated.fetch(:nodes),site:seed)
 diff=old_graph.compare(new_graph)
 before_failures=previous.fetch('failures').sort_by { |f|f.fetch('identity') }
 after_failures=generated.fetch(:failures).sort_by { |f|f.fetch('identity') }
 summary[:sites][seed]={selected_retained_identities:selected.size,baseline_roots:old_graph.roots.size,current_roots:new_graph.roots.size,comparison:diff.fetch('status'),missing_triples:diff.fetch('missing').size,extra_triples:diff.fetch('extra').size,baseline_export_failures:before_failures.size,current_export_failures:after_failures.size,existing_failures_unchanged:before_failures==after_failures,whole_site_export_complete:after_failures.empty?,baseline_graph_sha256:Digest::SHA256.hexdigest(old_graph.canonical),current_graph_sha256:Digest::SHA256.hexdigest(new_graph.canonical)}
 File.write("/tmp/runtime/integrated-revision2/#{seed}-rdf-private.json",JSON.generate(generated:generated,diff:diff))
end
summary[:network_attempts]=BilingualAcceptance::NetworkGuard.attempts
puts JSON.pretty_generate(summary)
exit(summary[:sites].values.all? { |v|v[:comparison]=='PASS' && v[:existing_failures_unchanged] } && summary[:network_attempts].empty? ? 0 : 1)
