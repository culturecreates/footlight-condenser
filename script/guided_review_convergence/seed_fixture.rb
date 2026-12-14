require 'stringio'
ENV['REVIEW_SCREENSHOTS'] ||= '/tmp/no-guided-screenshots'
raise 'Disposable UI DB only' unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database=='footlight_condenser_event_review_ui_test'
capture=->(file){previous=$stdout;buffer=StringIO.new;begin;$stdout=buffer;load Rails.root.join(file);ensure;$stdout=previous;end;JSON.parse(buffer.string)}
complex=capture.call('script/content_review/above_fold_fixture.rb')
chain=capture.call('script/content_review/multipage_fixture.rb')
site=Website.find(complex['above_fold_cases'].first['website_id'])
ordinary=site.webpages.event_pages.where(language:'fr').order(:id).second
fingerprint=->{[Website,Webpage,Source,Statement,Distillator::FetchCache,EventReviewAssessment].to_h{|model|[model.table_name,Digest::SHA256.hexdigest(JSON.generate(model.order(:id).map(&:attributes).as_json))]}}
rows=[{name:'ordinary',website_id:site.id,webpage_id:ordinary.id},{name:'bilingual-multiple-manual',**complex['above_fold_cases'].first.symbolize_keys},{name:'missing-and-retained',**complex['above_fold_cases'].last.symbolize_keys},{name:'multiple-documents',**chain['multipage_case'].slice('website_id','webpage_id').symbolize_keys}]
asset=Distillator::FetchCache.find(complex['asset_id']).body
puts JSON.generate(source:ENV.fetch('REVIEW_SOURCE'),cases:rows,asset:asset,before:fingerprint.call)
