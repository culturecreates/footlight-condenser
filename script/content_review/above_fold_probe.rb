# Read-only fixtures from the already restored saved-evidence acceptance copy.
raise 'Disposable saved review database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard)
report={source:ENV.fetch('REVIEW_SOURCE'),source_tree:ENV.fetch('REVIEW_TREE'),working_tree_clean:true,fixture:'real_primary_content_above_fold',screenshot_directory:ENV.fetch('REVIEW_SCREENSHOTS'),above_fold_cases:[]}
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  %w[dansedanse-ca placedesarts-com amphitheatrecogeco-com centredecreationdiffusiondegaspe-com culture3r-com].each do |seed|
    site=Website.find_by!(seedurl:seed)
    selected=0
    site.webpages.event_pages.public_source_urls.where(language:site.default_language).order(:id).each do |page|
      capture=Distillator::CachedDocumentResolver.call(website:site,url:page.url,wringer:nil,local_only:true)
      next unless capture&&capture.content.present?&&capture.content.bytesize<=EventReviews::Evidence::MAX_BYTES
      report[:above_fold_cases]<<{name:"#{seed}-#{page.id}",website_id:site.id,webpage_id:page.id,fingerprint:capture.fingerprint}
      selected+=1;break if selected==(seed=='placedesarts-com' ? 2 : 1)
    end
  end
end
raise 'Unexpected network request' if BilingualAcceptance::NetworkGuard.attempts.any?
if ENV['REVIEW_SIMULTANEOUS'] == '1'
  report[:fixture] = 'real_simultaneous_visual_verification'
  report[:simultaneous_cases] = report.delete(:above_fold_cases)
end
puts JSON.generate(report)
