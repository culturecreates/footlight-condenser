# Frozen saved-input mapping inventory. No fetch, extraction or assessment write.
raise 'Disposable review database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard)
labels = ['Facebook link', 'Title', 'Photo', 'Description', 'Dates', 'Location', 'Price']
report = { source: ENV.fetch('REVIEW_SOURCE'), tree: ENV.fetch('REVIEW_TREE'), cases: [], unavailable: [],
  qualification: 'Correspondence inventory for independent audit; automatic saved-value agreement is not a precision or semantic-truth verdict.' }
output = ENV.fetch('REVIEW_MAPPING_OUTPUT')
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  %w[dansedanse-ca placedesarts-com amphitheatrecogeco-com].each do |seed|
    site = Website.find_by!(seedurl: seed)
    pages = site.webpages.event_pages.public_source_urls.where(language: site.default_language).order(:id).to_a
    selected = []
    pages.each do |page|
      capture = Distillator::CachedDocumentResolver.call(website: site, url: page.url, wringer: nil, local_only: true)
      next unless capture && capture.content.present? && capture.content.bytesize <= EventReviews::Evidence::MAX_BYTES
      selected << page
      break if selected.size == 2
    end
    selected.each do |page|
      before = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      visual = EventReviews::VisualCapture.new(page)
      doc = Nokogiri::HTML.parse(visual.document.content)
      visual.fields.each do |field|
        row = field[:statement]
        next unless labels.include?(row.source.property.label) && row.webpage_id == page.id && (row.source.language.blank? || row.source.language == page.language)
        matches = field[:correspondences].map do |match|
          node = doc.at_xpath(match[:path])
          match.merge(original_input: (node.is_a?(Nokogiri::XML::Attr) ? node.value : node&.text).to_s.squish.truncate(650))
        end
        covered = matches.flat_map { |item| item[:retained_indices] }.uniq
        report[:cases] << { website: seed, webpage_id: page.id, url: page.url, fingerprint: visual.document.fingerprint,
          observed_at: visual.document.successful_refresh, source_id: row.source_id, statement_id: row.id,
          property: row.source.property.label, language: row.source.language.presence || 'shared', saved: row.cache,
          retained_values: field[:retained_values], mapped_values: covered.size, unmapped_values: field[:retained_values].size - covered.size,
          raw_selector_candidates: field[:match_count], default_outlines: field[:outlined], metadata_correspondences: field[:metadata],
          matches: matches, recognitions: field[:recognitions], uncertain_candidates: field[:diagnostics].size,
          diagnostics: field[:diagnostics].first(12), milliseconds_for_page: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - before) * 1000).round }
      end
      File.write(output, JSON.pretty_generate(report))
    rescue EventReviews::VisualCapture::Unavailable => error
      report[:unavailable] << { webpage_id: page.id, reason: error.message }
    end
  end
end
raise 'Unexpected network attempt' if BilingualAcceptance::NetworkGuard.attempts.any?
report[:totals] = { cases: report[:cases].size, retained_values: report[:cases].sum { |item| item[:retained_values].size },
  mapped_values: report[:cases].sum { |item| item[:mapped_values] }, unmapped_values: report[:cases].sum { |item| item[:unmapped_values] },
  raw_candidates: report[:cases].sum { |item| item[:raw_selector_candidates] }, outlines: report[:cases].sum { |item| item[:default_outlines] },
  correspondences: report[:cases].sum { |item| item[:matches].size } }
report[:network_attempts] = 0
File.write(output, JSON.pretty_generate(report))
puts JSON.generate(report.slice(:source, :totals, :qualification, :network_attempts))
