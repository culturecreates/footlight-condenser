# Seed one explicit obsolete-selector fault on a new isolated QA Website copy.
# Reuse CachedRun and the normal Statement refresh pipeline with pinned saved
# PageFetch input; never replace source input by a fabricated network success.
raise 'Disposable review work database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
ActiveJob::Base.queue_adapter = :test
ActiveRecord::Base.logger = Logger.new(File::NULL)
original = Website.find_by!(seedurl: 'dansedanse-ca')
seed = "review-loop-#{ENV.fetch('REVIEW_FIXTURE_TAG')}"
raise 'Fixture already exists; preserve its evidence and choose a new explicit tag' if Website.exists?(seedurl: seed)
health = Health::Evidence.new(website: original)
members = health.current_resolved.values.first(2).flatten
rows = Statements::EffectiveSelection.apply(Statement.where(webpage_id: members.map(&:id), selected_individual: true)).includes(:source, :webpage).to_a
candidate = rows.find { |row| row.webpage.language == 'fr' && row.source.property.label == 'Title' && !row.manual? }
raise 'Compatible nonmanual FR Title required' unless candidate
SourceTests::CachedRun.local_expansion(candidate.source)
report = { source: ENV.fetch('REVIEW_SOURCE'), qualification: 'Controlled obsolete selector on QA copy of real retained Danse input; no defect seeded into original data', original_website: original.id }
source_map = {}; page_map = {}; row_map = {}
Website.transaction do
  copy = original.dup
  copy.assign_attributes(seedurl: seed, name: "Controlled review loop #{seed}", test_copy_of_website_id: original.id, schedule_every_days: nil, schedule_time: nil, monitorable: false)
  copy.save!
  report[:qa_website] = copy.id
  rows.map(&:source).uniq(&:id).each do |source|
    clone = source.dup; clone.website = copy; clone.save!; source_map[source.id] = clone
  end
  members.each do |page|
    clone = page.dup; clone.website = copy
    clone.rdf_uri = page.rdf_uri.sub('dansedanse-ca_', "#{seed}_")
    clone.save!; page_map[page.id] = clone
  end
  rows.each do |row|
    clone = row.dup; clone.webpage = page_map.fetch(row.webpage_id); clone.source = source_map.fetch(row.source_id)
    clone.save!; row_map[row.id] = clone
  end
end
site = Website.find(report.fetch(:qa_website))
target = row_map.fetch(candidate.id)
source = target.source
correct_algorithm = source.algorithm_value
source.update!(algorithm_value: 'xpath=//condenser-review-seeded-obsolete-selector')
protected = row_map.values.find { |row| row.id != target.id && row.webpage.language == 'fr' && row.source.property.label == 'Title' }
raise 'Representative title required' unless protected
protected.update_columns(manual: true, cache: "QA protected manual correction #{seed}", status: 'ok')
protected_before = protected.reload.attributes
others_before = row_map.values.reject { |row| row.id == target.id }.to_h { |row| [row.id, row.reload.attributes] }
document = Distillator::CachedDocumentResolver.call(website: site, url: target.webpage.url, wringer: nil, local_only: true)
raise 'Inherited saved capture required' unless document && document.provenance[:namespace] == 'inherited_read_only'
# PageFetch is the production first-document reuse contract. Feed authentic
# retained content/status/time/provider as explicit QA replay provenance.
fetch = { status: :ok, body: document.content, http_code: document.http_response_code, headers: {},
  wringer: { cache_id: document.id, cache_hit: true, backend: 'qa_saved_capture_replay', source_fetched_at: document.successful_refresh.iso8601(6), source_timestamp_basis: 'retained_capture' } }
fetch[:fetch_provenance] = Statements::FetchProvenance.document(target.webpage.url, fetch)
page_fetch = Statements::PageFetch.new(render_js: false, scrape_options: {})
page_fetch.call { fetch }
failure = ApplicationController.helpers.refresh_statement_helper(target, page_fetch: page_fetch)
raise 'Obsolete selector must record a failed attempt and preserve last good content' if failure[:saved] || failure[:errors].empty?
target = Statement.find(target.id)
initial = EventReviews::Evidence.new(target)
EventReviews::Assess.call(website: site, statement_ids: [target.id], tokens: { target.id.to_s => EventReviews::Assess.token(initial) }, request_key: SecureRandom.uuid,
  verdict: 'extraction_mismatch', reviewer: 'Automated offline QA', note: 'Controlled obsolete selector on unchanged real saved input; administrator diagnosis fixture, not a live publisher finding.', reference: 'Pinned retained publisher capture and original working Source', capture_assessment: 'not_verified')
problem_before = Health::AffectedPopulation.call(website: site, filters: { population: 'failed_attempts' })
raise 'Seeded failed attempt not in Health population' unless problem_before[:rows].any? { |row| row[:statement_id] == target.id }
wrong = SourceTests::CachedRun.call(source: source, webpage: target.webpage, expected_fingerprint: document.fingerprint)
right = SourceTests::CachedRun.call(source: source, webpage: target.webpage, expected_fingerprint: document.fingerprint, draft_algorithm: correct_algorithm)
other_document = Distillator::CachedDocumentResolver.call(website: site, url: protected.webpage.url, wringer: nil, local_only: true)
unaffected = SourceTests::CachedRun.call(source: source, webpage: protected.webpage, expected_fingerprint: other_document.fingerprint, draft_algorithm: correct_algorithm)
raise 'Draft did not demonstrate the selector correction' unless wrong['outcome'] == 'completed_empty' && right['outcome'] == 'completed' && unaffected['outcome'] == 'completed'
source.update!(algorithm_value: correct_algorithm)
target.reload # Source edit and refresh are separate requests in the real UI.
raise 'Fresh Source definition not loaded' unless target.source.algorithm_value == correct_algorithm
refresh = ApplicationController.helpers.refresh_statement_helper(target, page_fetch: page_fetch)
raise "Targeted refresh failed: #{refresh[:errors].inspect}" unless refresh[:saved] && refresh[:errors].empty?
target.reload
problem_after = Health::AffectedPopulation.call(website: site, filters: { population: 'failed_attempts' })
raise 'Corrected attempt remains in Health failed-attempt population' if problem_after[:rows].any? { |row| row[:statement_id] == target.id }
raise 'Protected manual Statement changed' unless protected_before == protected.reload.attributes
raise 'Unrelated Statement changed' unless others_before.all? { |id, attributes| attributes == Statement.find(id).attributes }
prior = EventReviewAssessment.find_by!(statement_id: target.id)
raise 'Original evidence was silently requalified' if prior.evidence_version == EventReviews::Evidence.new(target).version
proof = EventReviews::Assess.token(EventReviews::Evidence.new(target))
key = SecureRandom.uuid
args = { statement_ids: [target.id], tokens: { target.id.to_s => proof }, request_key: key, verdict: 'inconclusive', reviewer: 'Automated offline QA',
  note: 'Concurrent retry qualification only; not independent human certification.', reference: '', capture_assessment: 'not_verified' }
receipts = 2.times.map do
  Thread.new { ActiveRecord::Base.connection_pool.with_connection { EventReviews::Assess.call(website: Website.find(site.id), **args).sole.id } }
end.map(&:value)
raise 'Concurrent retry duplicated receipts' unless receipts.uniq.one? && EventReviewAssessment.where(request_key: key).count == 1
raise 'Network attempted during QA correction' if BilingualAcceptance::NetworkGuard.attempts.any?
report.merge!(status: 'PASS_CONTROLLED_QA_LOOP', target_statement: target.id, source_id: source.id, fingerprint: document.fingerprint,
  diagnosis: 'Seeded failed extraction; real original Source was not defective and operator review flags are not cleared', before_failed_attempt: true, after_failed_attempt: false,
  same_document_wrong: wrong['outcome'], same_document_corrected: right['outcome'], representative: unaffected['outcome'],
  normal_refresh_saved: refresh[:saved], stale_original_assessment: true, manual_and_unrelated_preserved: true,
  concurrent_retry_receipts: receipts.uniq.size, identity_preservation: page_map.all? { |old_id, page| page.reload.rdf_uri == Webpage.find(old_id).rdf_uri.sub('dansedanse-ca_', "#{seed}_") },
  network_attempts: 0, authorized_changes: 'New QA Website/Sources/Webpages/Statements and two assessment receipts; one explicit QA Source correction and targeted Statement refresh. Original rows unchanged.')
puts JSON.pretty_generate(report)
