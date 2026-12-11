# Read-only recovered-data census; detailed records remain in private output.
require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
require_relative '../../config/environment'
raise 'Disposable target required' unless ActiveRecord::Base.connection.select_value('SELECT current_database()') == 'footlight_condenser_native_mission_work'
raise 'Read-only session required' unless ActiveRecord::Base.connection.select_value('SHOW transaction_read_only') == 'on'
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
output = ENV.fetch('MISSION_PRIVATE_OUTPUT')
raise 'Preserve previous evidence' if File.exist?(output)
File.umask(0o077)
report = Health::PlaceQuality.call(as_of: ENV['MISSION_AS_OF'] ? Time.iso8601(ENV.fetch('MISSION_AS_OF')) : Time.current)
File.write(output, JSON.generate(report))
summary = report.except(:places).merge(source: ENV.fetch('MISSION_SOURCE'),
  implementation_sha256: Digest::SHA256.file(Rails.root.join('app/services/health/place_quality.rb')).hexdigest,
  finding_counts: report[:places].flat_map { |place| place[:findings] }.tally,
  identities_with_current_references: report[:places].count { |place| place[:current_events].positive? },
  identities_with_duplicate_suggestions: report[:places].count { |place| place[:potential_duplicates].any? },
  network_attempts: BilingualAcceptance::NetworkGuard.attempts,
  detailed_evidence_sha256: Digest::SHA256.file(output).hexdigest)
puts JSON.pretty_generate(summary)
