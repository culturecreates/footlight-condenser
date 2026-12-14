require 'json'
raise 'Disposable UI DB only' unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database=='footlight_condenser_event_review_ui_test'
fixture=JSON.parse(File.read(ENV.fetch('GUIDED_FIXTURE')))
current=[Website,Webpage,Source,Statement,Distillator::FetchCache,EventReviewAssessment].to_h{|model|[model.table_name,Digest::SHA256.hexdigest(JSON.generate(model.order(:id).map(&:attributes).as_json))]}
raise 'Unexpected data mutation' unless current==fixture['before']
puts JSON.generate(source:ENV.fetch('REVIEW_SOURCE'),preserved:true,tables:current.keys,assessments:EventReviewAssessment.count)
