# Diagnose frozen published identities against saved snapshot state; no exports/fetches.
require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
require_relative '../../config/environment'
raise 'Disposable target required' unless ActiveRecord::Base.connection.select_value('SELECT current_database()') == 'footlight_condenser_native_mission_work'
raise 'Read-only session required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only') == 'on'
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
File.umask(0o077)
out = ENV.fetch('MISSION_PRIVATE_OUTPUT')
raise 'Preserve previous evidence' if File.exist?(out)
report = { source: ENV.fetch('MISSION_SOURCE'), as_of: Time.current.iso8601(6), sites: {} }
%w[placedesarts-com amphitheatrecogeco-com].each do |seed|
  site = Website.find_by!(seedurl: seed)
  frozen = JSON.parse(File.read(File.expand_path("../../../upload/#{seed}.json", __dir__)))
  frozen_roots = frozen.select { |node| node['@id'].start_with?("http://kg.footlight.io/resource/#{seed}_") &&
    !node['@id'].include?('#') && (Array(node['@type']) & %w[http://schema.org/Event http://schema.org/EventSeries]).any? }.pluck('@id').sort
  baseline = JSON.parse(File.read(File.expand_path("../../../runtime/native-mission-rdf-baseline/#{seed}-private.json", __dir__)))
  controller = EventsController.new
  grouped = controller.website_statements_by_event(seed)
  publishable = grouped.select { |_key, data| controller.event_publishable?(data) }.keys.map { |key| Webpages::PublisherUrl.canonical_identity(key) }.sort
  pages_by_identity = site.webpages.event_pages.to_a.group_by { |page| Webpages::PublisherUrl.canonical_identity(page.rdf_uri) }
  rows = (frozen_roots | publishable).sort.map do |uri|
    pages = pages_by_identity.fetch(uri, [])
    state = grouped.find { |key, _data| Webpages::PublisherUrl.canonical_identity(key) == uri }&.last
    failure = baseline['failures'].find { |entry| Webpages::PublisherUrl.canonical_identity(entry['identity']) == uri }
    generated = baseline['nodes'].any? { |node| node['@id'] == uri && (Array(node['@type']) & %w[http://schema.org/Event http://schema.org/EventSeries]).any? }
    selected = Statements::EffectiveSelection.apply(Statement.where(webpage_id: pages.map(&:id), selected_individual: true)).includes(source: :property)
    fields = selected.select { |row| row.source.property.label.in?(%w[Title Dates Location VirtualLocation]) }
      .group_by { |row| [row.source.property.label, row.source.language] }
      .map { |(label, language), members| { property: label, language: language, selected_count: members.size, statuses: members.pluck(:status).tally, manual: members.count(&:manual?) } }
    classification = if failure
      'export_cardinality_failure'
    elsif generated && frozen_roots.include?(uri)
      'identity_preserved_semantics_require_graph_comparison'
    elsif pages.empty?
      'absent_from_snapshot_timing_or_scope_unproven'
    elsif !publishable.include?(uri)
      if state.nil? && pages.all? { |page| page.archive_date.nil? }
        'missing_archive_date_excluded_by_existing_export_query'
      else
        'saved_publishability_difference'
      end
    else
      'unexplained_generation_difference'
    end
    { identity: uri, frozen: frozen_roots.include?(uri), snapshot_publishable: publishable.include?(uri), generated: generated,
      webpage_ids: pages.pluck(:id), languages: pages.pluck(:language).uniq, archive_dates: pages.pluck(:archive_date).map { |date| date&.iso8601 }.uniq,
      past_archive_only: pages.any? && pages.all? { |page| page.archive_date && page.archive_date < Time.current },
      required_selections: fields, classification: classification, export_failure: failure }
  end
  report[:sites][seed] = { frozen_roots: frozen_roots.size, snapshot_publishable: publishable.size,
    frozen_not_publishable: (frozen_roots - publishable).size, publishable_not_frozen: (publishable - frozen_roots).size,
    classification_counts: rows.pluck(:classification).tally, identities: rows }
end
report[:network_attempts] = BilingualAcceptance::NetworkGuard.attempts
File.write(out, JSON.generate(report))
puts JSON.pretty_generate(report.merge(sites: report[:sites].transform_values { |site| site.except(:identities) },
  detailed_evidence_sha256: Digest::SHA256.file(out).hexdigest))
