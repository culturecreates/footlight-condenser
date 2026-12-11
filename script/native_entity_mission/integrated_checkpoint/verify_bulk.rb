require_relative 'qa_preload'
ActiveRecord::Base.logger=Logger.new(File::NULL)
Rails.logger.level=Logger::FATAL
raise 'Read-only required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only')=='on'
info=JSON.parse(File.read('/tmp/runtime/integrated-revision2/bulk-fixture.json'))
result={status:'PASS_BULK_DATA_RDF',rows:{}}
info.fetch('rows').each do |kind,fixture|
 row=Statement.find(fixture.fetch('statement_id'))
 operations=EntityReviewOperation.where(kind:'location_refresh',statement_id:row.id)
 outcomes=operations.map { |op|op.details.fetch('result').fetch('status') }
 expected={'first'=>'refreshed','second'=>'refreshed','broken'=>'failed','deferred'=>'deferred','ambiguous'=>'held_ambiguous_or_unknown','reviewed'=>'protected'}.fetch(kind)
 raise "Wrong outcome #{kind}" unless outcomes==[expected]
 links=JsonUriWrapper.extract_uris_from_cache(row.cache)
 publishable=Webpage.publishable.where(id:row.webpage_id).exists?
 if %w[first second].include?(kind)
  raise 'Wrong linked RDF identity' unless links==[info.fetch('venue_uri')]
  raise 'Resolved Event not publishable' unless publishable
  nodes=JSON.parse(JsonldGenerator.dump_events([row.webpage.rdf_uri]))
  root=nodes.find { |node|node['@id']==Webpages::PublisherUrl.canonical_identity(row.webpage.rdf_uri) }
  raise 'Exported Location differs' unless root.fetch('http://schema.org/location').sole.fetch('@id')==Webpages::PublisherUrl.canonical_identity(info.fetch('venue_uri'))
 else
  raise 'Existing cache overwritten' unless row.cache==fixture.fetch('cache')
  if %w[ambiguous reviewed].include?(kind)
   fingerprint=ActiveRecord::Base.connection.select_value("SELECT md5(row_to_json(t)::text) FROM (SELECT * FROM statements WHERE id=#{row.id}) t")
   raise 'Protected/ambiguous Statement altered' unless fingerprint==fixture.fetch('before_row_md5')
  end
 end
 result[:rows][kind]={outcome:outcomes.sole,operation_count:operations.count,publishable:publishable,links:links}
end
result[:queued_jobs]=ActiveJob::Base.queue_adapter.enqueued_jobs.size
result[:network_attempts]=BilingualAcceptance::NetworkGuard.attempts
result[:email_deliveries]=ActionMailer::Base.deliveries.size
raise 'Unexpected external work' unless result[:queued_jobs].zero? && result[:network_attempts].empty? && result[:email_deliveries].zero?
puts JSON.pretty_generate(result)
