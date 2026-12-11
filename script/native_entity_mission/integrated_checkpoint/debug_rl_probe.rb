require_relative 'qa_preload'
ActiveRecord::Base.logger=Logger.new(File::NULL)
Rails.logger.level=Logger::FATAL
raise 'Read-only probe required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only')=='on'
site=Website.find_by!(seedurl:'amphitheatrecogeco-com')
results=[]
chosen=nil
site.sources.joins(property: :rdfs_class).where(selected:true,properties:{label:['Webpage URL List','URI List','Pairing Key List']},rdfs_classes:{name:'ResourceList'}).order(:id).each do |source|
 SourceTests::CachedRun.sample_scope(source).order(:id).limit(97).each do |page|
  begin
   receipt=SourceTests::CachedRun.call(source:source,webpage:page,retain_document:true)
   count=receipt.dig('result','value').is_a?(Array) ? receipt.dig('result','value').size : receipt.dig('result','collection_count')
   item={source_id:source.id,webpage_id:page.id,outcome:receipt['outcome'],count:count,fingerprint:receipt['document_fingerprint'],snapshot_token:receipt['snapshot_token'],algorithm_digest:receipt['algorithm_digest'],algorithm:source.algorithm_value,steps:receipt['steps'].map { |s|o=s.fetch('output');{type:s['type'],code:s['code'],count:o['value'].is_a?(Array) ? o['value'].size : o['collection_count']} }}
   results << item
   if count==11
    chosen=item
    draft=source.algorithm_value.to_s+';ruby=$array+[$array.first];ruby=$array.uniq'
    revised=SourceTests::CachedRun.call(source:source,webpage:page,snapshot_token:receipt['snapshot_token'],draft_algorithm:draft)
    item[:draft_steps]=revised['steps'].map { |s|o=s.fetch('output');{type:s['type'],count:o['value'].is_a?(Array) ? o['value'].size : o['collection_count']} }
    item[:draft_algorithm]=draft
    item[:draft_mode]=revised['algorithm_mode']
    raise 'Draft accumulator mismatch' unless item[:draft_steps].last(2).map { |s|s[:count] }==[12,11]
    break
   end
  rescue SourceTests::CachedRun::Unavailable => error
   results << {source_id:source.id,webpage_id:page.id,status:'INCONCLUSIVE',reason:error.class.name}
  end
 end
 break if chosen
end
output={source:'17e3cab5779ae1ac00d849fc8d51d483150cdedc',chosen:chosen,cases:results,network_attempts:BilingualAcceptance::NetworkGuard.attempts,scope:'Actual saved Cogeco HTML, current saved ResourceList DSL, local no-fetch diagnostic sandbox. Draft does not save Source or Statements.'}
puts JSON.pretty_generate(output)
