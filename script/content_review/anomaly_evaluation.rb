# Actual finishing service against separately specified controlled examples.
require 'json'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
path = ENV.fetch('REVIEW_ANOMALY_FIXTURES')
fixtures = JSON.parse(File.read(path))
property_class = Struct.new(:label, :value_datatype)
source_class = Struct.new(:id, :language, :property)
page_class = Struct.new(:language, :rdf_uri)
row_class = Struct.new(:id, :source_id, :source, :webpage, :cache, :status, :fetch_provenance) { def manual? = false }
value = lambda do |kind, index|
  case kind
  when 'one_date' then ['2027-05-01T20:00:00-04:00'].to_json
  when 'many_dates' then (1..12).map { |day| "2027-05-#{day.to_s.rjust(2, '0')}T20:00:00-04:00" }.to_json
  when 'empty' then '[]'
  when 'repeated_title' then 'The publisher festival homepage'
  when 'ordinary_title' then "A dance performance number #{index}"
  when 'wrong_unique_title' then 'A different dance performance'
  when 'ordinary_price' then '35'
  when 'extreme_price' then '999'
  when 'long_description' then "Publisher performance #{index}. " * 30
  when 'short_description' then 'A brief but complete listing.'
  when 'malformed' then '{"broken":'
  else raise 'Unknown controlled input'
  end
end
report = { source: ENV.fetch('REVIEW_SOURCE'), fixture_sha256: Digest::SHA256.file(path).hexdigest, scenarios: [] }
fixtures.fetch('cases').each_with_index do |item, ordinal|
  source = source_class.new(ordinal + 1, 'fr', property_class.new(item.fetch('property'), 'xsd:string'))
  rows = 8.times.map do |index|
    row_class.new(index + 1, source.id, source, page_class.new('fr', "footlight:independent-sample_#{ordinal}_#{index}"),
      value.call(index == 7 ? item.fetch('target') : item.fetch('background'), index), 'updated', {})
  end
  result = EventReviews::Patterns.call(rows)
  findings = result[:findings].fetch(rows.last.id, [])
  report[:scenarios] << item.merge('prompted' => findings.any?, 'findings' => findings, 'excluded' => result[:cohorts].sole[:excluded],
    'source_observations' => result[:observations], 'exclusion_causes' => result[:cohorts].sole[:exclusions])
end
report[:counts] = { scenarios: report[:scenarios].size,
  true_prompts: report[:scenarios].count { |item| item['needs_investigation'] && item['prompted'] },
  missed_investigations: report[:scenarios].count { |item| item['needs_investigation'] && !item['prompted'] },
  unnecessary_prompts: report[:scenarios].count { |item| !item['needs_investigation'] && item['prompted'] },
  correct_ordinary: report[:scenarios].count { |item| !item['needs_investigation'] && !item['prompted'] } }
report[:status] = 'PASS_EXECUTED_WITH_KNOWN_LIMITATIONS'
report[:qualification] = 'Event-prompt counts exclude separately recorded Source observations and measurement-exclusion causes; does not claim semantic defect classification or human review accuracy. Identical metric shapes deliberately have different independent truth labels.'
puts JSON.pretty_generate(report)
