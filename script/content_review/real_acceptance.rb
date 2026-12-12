# Read-only saved-input qualification; no publisher requests or export delivery.
raise 'Disposable content-review database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
require_relative '../support/bilingual_acceptance/generation'
require_relative '../support/bilingual_acceptance/graph'
ActiveRecord::Base.logger = Logger.new(File::NULL)
ActiveJob::Base.queue_adapter = :test
as_of = Time.iso8601('2026-12-11T15:30:00Z')
result = { source: ENV.fetch('REVIEW_SOURCE'), as_of: as_of.iso8601, harness_sha256: Digest::SHA256.file(__FILE__).hexdigest, status: 'PASS_WITH_LIMITATIONS', sites: {}, rdf: {} }
checkpoint = -> { File.write(File.join(ENV.fetch('REVIEW_OUTPUT_DIR', '/tmp/content-review-results'), 'real-acceptance-progress.json'), JSON.pretty_generate(result)) }
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  %w[dansedanse-ca placedesarts-com amphitheatrecogeco-com].each do |seed|
    site = Website.find_by!(seedurl: seed)
    evidence = Health::Evidence.new(website: site, as_of: as_of)
    selected = Statement.where(webpage_id: evidence.pages.map(&:id), selected_individual: true).includes(:webpage, source: :property)
    effective = Statements::EffectiveSelection.apply(selected).to_a.group_by(&:webpage_id)
    failed_pages = Health::AcquisitionObservation.new(evidence).failed_attempt_rows(evidence.pages.map(&:id)).map { |item| item[:webpage_id] }.uniq
    cases = evidence.groups.map do |identity, pages|
      rows = pages.flat_map { |page| effective.fetch(page.id, []) }
      flags = []
      flags << (evidence.current_resolved.key?(identity) ? 'current' : 'unresolved')
      flags << 'missing_requirement' if evidence.current_requirements.fetch(identity, []).any?
      flags << 'manual' if rows.any?(&:manual?)
      flags << 'failed_attempt' if pages.any? { |page| failed_pages.include?(page.id) }
      flags << 'multiple_dates' if rows.any? { |row| row.source.property.label == 'Dates' && (JSON.parse(row.cache.to_s).size > 1 rescue false) }
      flags << 'changed_or_failed' if rows.any? { |row| row.status.in?(%w[updated missing problem]) }
      default = pages.find { |page| page.language == site.default_language }
      document = default && Distillator::CachedDocumentResolver.call(website: site, url: default.url, wringer: nil, local_only: true)
      usable = document && document.content.is_a?(String) && document.content.present? && document.content.bytesize <= EventReviews::Evidence::MAX_BYTES
      flags << (usable ? 'saved_capture' : 'missing_capture')
      { identity: identity, pages: pages.map(&:id), tags: flags, default_page: default, document: document, rows: rows }
    end
    sample = if seed == 'dansedanse-ca'
      cases
    else
      ordinary = cases.select { |item| (item[:tags] & %w[current saved_capture]).size == 2 && !item[:tags].include?('missing_requirement') && !item[:tags].include?('failed_attempt') }.first(12)
      stratified = %w[missing_requirement manual multiple_dates changed_or_failed unresolved missing_capture].flat_map { |tag| cases.select { |item| item[:tags].include?(tag) }.first(5) }
      if seed == 'amphitheatrecogeco-com'
        varied = ordinary.first(5) + cases.select { |item| item[:tags].include?('failed_attempt') } + cases.select { |item| item[:tags].include?('unresolved') && item[:tags].include?('saved_capture') }.first(2) + cases.select { |item| item[:tags].include?('missing_capture') }.first(2)
        (varied + cases).uniq { |item| item[:identity] }.first(12)
      else
        (ordinary + stratified + cases).uniq { |item| item[:identity] }.first(40)
      end
    end
    observations = sample.map do |item|
      current = item.except(:default_page, :document, :rows).merge(capture_fingerprint: item[:document]&.fingerprint,
        capture_observed_at: item[:document]&.successful_refresh, http_status: item[:document]&.http_response_code)
      begin
        visual = EventReviews::VisualCapture.new(item[:default_page])
        current[:visual] = { status: 'PASS_RENDERABLE', fields: visual.fields.size, outlined: visual.fields.sum { |field| field[:outlined] }, metadata: visual.fields.sum { |field| field[:metadata] }, unmapped: visual.fields.count { |field| field[:outlined].zero? && field[:metadata].zero? }, with_warnings: visual.fields.count { |field| field[:warnings].any? }, bytes: visual.html.bytesize }
      rescue EventReviews::VisualCapture::Unavailable => error
        current[:visual] = { status: 'INCONCLUSIVE', reason: error.message }
      end
      current
    end
    populations = %w[current_requirements failed_attempts missing_status problem_status saved_dates_without_confirmed_temporal_status].to_h do |population|
      filters = { population: population }
      membership = Health::AffectedPopulation.new(evidence, filters).review_membership
      review = EventReviews::IndexQuery.new(website: site, population_filters: filters, per_page: 50, as_of: as_of).call
      [population, { members: membership[:total], events: membership[:event_count], review_events: review.total_events,
        equal: membership[:event_count] == review.total_events }]
    end
    result[:status] = 'FAIL' unless populations.values.all? { |population| population[:equal] }
    result[:sites][seed] = { website_id: site.id, event_pages: evidence.total_pages, logical_identities: evidence.groups.size,
      current: evidence.current_resolved.size, temporal: evidence.temporal_resolution, current_requirements_missing: evidence.current_requirements.count { |_, issues| issues.any? },
      sample: observations, exact_health_handoffs: populations }
    checkpoint.call
    uris = EventsController.new.publishable_events(seed).map(&:to_s).sort
    generated = BilingualAcceptance::Generation.call(uris)
    graph = BilingualAcceptance::Graph.new(nodes: generated.fetch(:nodes), site: seed)
    rdf = { selected: uris.size, roots: graph.roots.size, failures: generated.fetch(:failures), graph_sha256: Digest::SHA256.hexdigest(graph.canonical) }
    if seed != 'dansedanse-ca'
      prior = JSON.parse(File.read(File.join(ENV.fetch("REVIEW_SNAPSHOT_RDF_DIR", "/workspace/scratch/bdfe72e18079/runtime/native-mission-rdf-baseline"), "#{seed}-private.json")))
      baseline = BilingualAcceptance::Graph.new(nodes: prior.fetch('nodes'), site: seed)
      comparison = baseline.compare(graph)
      frozen = BilingualAcceptance::Graph.new(nodes: JSON.parse(File.read(File.join(ENV.fetch("REVIEW_FROZEN_RDF_DIR", "/workspace/scratch/bdfe72e18079/upload"), "#{seed}.json"))), site: seed)
      published = frozen.compare(graph)
      rdf.merge!(retained_snapshot_comparison: comparison.fetch('status'), missing_triples: comparison.fetch('missing').size,
        extra_triples: comparison.fetch('extra').size, preexisting_failures_unchanged: prior.fetch('failures').sort_by { |row| row.fetch('identity') } == generated.fetch(:failures).sort_by { |row| row.fetch('identity') },
        frozen_published: { status: published.fetch('status'), roots: frozen.roots.size, missing_triples: published.fetch('missing').size, extra_triples: published.fetch('extra').size, qualification: 'Existing discrepancy, not newly accepted parity' })
      result[:status] = 'FAIL' unless rdf[:retained_snapshot_comparison] == 'PASS' && rdf[:preexisting_failures_unchanged]
    end
    result[:rdf][seed] = rdf
    checkpoint.call
  end
end
result[:network_attempts] = BilingualAcceptance::NetworkGuard.attempts
raise 'Network attempted' if result[:network_attempts].any?
puts JSON.pretty_generate(result)
exit(result[:status] == 'FAIL' ? 1 : 0)
