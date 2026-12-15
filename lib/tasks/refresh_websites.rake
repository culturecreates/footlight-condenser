namespace :footlight do
  desc "This task is called by the Heroku scheduler add-on"
  task :refresh_websites => :environment do
    # Evaluate expected delivery independently of successful scheduling or export.
    Monitoring::DeliveryAudit.call
    ExportGraphToDatabus.check_schedule(
      ENV.fetch("ARTSDATA_CALLBACK_BASE_URL", "https://footlight-condenser.herokuapp.com")
    )
  end
end
