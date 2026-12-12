# Existing local Source test executor, retained documents and explicit draft.
raise 'Disposable review work database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
ActiveRecord::Base.logger = Logger.new(File::NULL)
site = Website.find_by!(seedurl: 'amphitheatrecogeco-com')
report = { source: ENV.fetch('REVIEW_SOURCE'), cases: [], chosen: nil }
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  sources = site.sources.joins(property: :rdfs_class).where(selected: true, properties: { label: ['Webpage URL List', 'URI List', 'Pairing Key List'] }, rdfs_classes: { name: 'ResourceList' }).order(:id)
  sources.each do |source|
    SourceTests::CachedRun.sample_scope(source).order(:id).limit(97).each do |page|
      begin
        receipt = SourceTests::CachedRun.call(source: source, webpage: page, retain_document: true)
        count = receipt.dig('result', 'value').is_a?(Array) ? receipt.dig('result', 'value').size : receipt.dig('result', 'collection_count')
        item = { source_id: source.id, webpage_id: page.id, outcome: receipt['outcome'], count: count, fingerprint: receipt['document_fingerprint'], algorithm_digest: receipt['algorithm_digest'],
          steps: receipt['steps'].map { |step| output = step.fetch('output'); { type: step['type'], count: output['value'].is_a?(Array) ? output['value'].size : output['collection_count'] } } }
        report[:cases] << item
        next unless count == 11
        draft = source.algorithm_value.to_s + ';ruby=$array+[$array.first];ruby=$array.uniq'
        revised = SourceTests::CachedRun.call(source: source, webpage: page, snapshot_token: receipt.fetch('snapshot_token'), draft_algorithm: draft)
        counts = revised['steps'].last(2).map { |step| output = step.fetch('output'); output['value'].is_a?(Array) ? output['value'].size : output['collection_count'] }
        raise 'Draft accumulator mismatch' unless counts == [12, 11] && revised['document_fingerprint'] == receipt['document_fingerprint'] && revised['algorithm_mode'] == 'draft'
        report[:chosen] = item.merge(initial_accumulator: 0, draft_tail_counts: counts, same_document: true)
        break
      rescue SourceTests::CachedRun::Unavailable => error
        report[:cases] << { source_id: source.id, webpage_id: page.id, status: 'INCONCLUSIVE', reason: error.message }
      end
    end
    break if report[:chosen]
  end
end
report[:status] = report[:chosen] ? 'PASS_SAME_DOCUMENT_DSL' : 'INCONCLUSIVE'
report[:network_attempts] = BilingualAcceptance::NetworkGuard.attempts
raise 'Network attempted' if report[:network_attempts].any?
puts JSON.pretty_generate(report)
