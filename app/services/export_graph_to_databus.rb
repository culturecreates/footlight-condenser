class ExportGraphToDatabus
  def self.export_events(seedurl, root_url, **authorization)
    site = Website.find_by(seedurl: seedurl)
    # Preserve the QA-specific rejection even when the environment is blocked.
    raise ArgumentError, "Artsdata publishing is disabled for QA website copies" if site&.test_copy_of_website_id.present?
    Distillator::PublicationPolicy.authorize_delivery!(site, **authorization)

    # Create Graph
    event_controller = EventsController.new
    publishable = event_controller.publishable_events(seedurl)
    dump = JsonldGenerator.dump_events(publishable) do |uri, error|
      receipt = { rdf_uri: uri, error_class: error.class.name, reason: error.message.to_s.first(500) }
      Rails.logger.warn(event: "publication.event_excluded", seedurl: seedurl, **receipt)
      yield receipt if block_given?
    end
    resources_controller = ResourcesController.new
    other_entities = resources_controller.other_entities(seedurl) # other than events
    dump_other_entities = JsonldGenerator.dump_resources_besides_events(other_entities)
    # combine dumps
    dump = (JSON.parse(dump) + JSON.parse(dump_other_entities)).to_json

    # Databus variables
    helpers = ApplicationController.helpers
    file = helpers.make_databus_file(seedurl)
    artifact = helpers.make_databus_artifact(seedurl)
    group = helpers.make_databus_group
    version = helpers.make_databus_version
    download_url = helpers.make_databus_download_url(seedurl,version)

    report_callback_url = "#{root_url}/messages/webhook.json?artifact=#{artifact}"

    # Save to S3
    result = save_on_s3(jsonld: dump, artifact: artifact, version: version, file: file, **authorization)
    Rails.logger.debug "Result of save_on_s3: #{result.inspect}"

    if result && !result.is_a?(Exception)
      # Add to Artsdata Databus
      result = add_to_databus(group: group, artifact: artifact, download_url: download_url, download_file: file, version: version, report_callback_url: report_callback_url, **authorization)
      Rails.logger.debug "Result of add_to_databus: #{result.inspect}"


    end

    result
  end

  ##
  # Check the schedule for each website and refresh export if needed.
  # Call this method every hour with a cron job.
  # INPUT: root_url = root url for callback mechanism to get reports
  # For each website use:
  #    website.last_refresh = dateTime of last refresh
  #    website.schedule_time = time of day to refresh
  #    website.schedule_every_days = days to wait before refresh
  def self.check_schedule(root_url)
    Distillator::Pacing::Maintenance.call
    Distillator::RefreshCycle.where(status: %w[running blocked ready]).find_each(&:reconcile!)
    websites = Website.all
    websites.each do |website|
      next unless website.refresh_scheduled?
      schedule_every_days = website.schedule_every_days
      last_refresh = website.last_refresh

      # ensure that the number of days has passed
      days_past = Time.zone.now.at_beginning_of_day - last_refresh.at_beginning_of_day
      next unless days_past >= schedule_every_days.days
         
      # ensure that the scheduled time of day has passed
      next unless Time.now.utc.strftime( "%H%M" ) >= website.schedule_time.utc.strftime( "%H%M" )
            
      # refresh webpages
      Distillator::RefreshCycle.schedule!(website: website, root_url: root_url)
    end
  end

  # Save a JSON-LD on S3
  def self.save_on_s3(jsonld:, artifact:, version:, file:, **authorization)
    Distillator::PublicationPolicy.with_artifact(artifact, **authorization) do
      unless [artifact, version, file].all? { |value| safe_artifact_segment?(value) }
        raise Distillator::PublicationPolicy::Denied.new(:artifact, "Invalid Databus artifact path")
      end
      bucket = "data.culturecreates.com"

      begin
      client = Aws::S3::Client.new(
        region: "ca-central-1", 
        access_key_id: ENV["ACCESS_KEY_ID"], 
        secret_access_key: ENV["SECRET_ACCESS_KEY"]
      )

      client.put_object(
        bucket: bucket,
        key: "databus/culture-creates/footlight/#{artifact}/#{version}/#{file}", 
        body: jsonld,
        cache_control: 'max-age=0'
      )
      rescue Aws::Sigv4::Errors::MissingCredentialsError => credentials_error
        credentials_error
      end
    end
  end

  def self.add_to_databus(group:, artifact:, download_url:, download_file:, version:, report_callback_url:, shacl_file: 'artsdata', **authorization)
    Distillator::PublicationPolicy.with_artifact(artifact, **authorization) do
      # Do not allow a different artifact's download URL to be submitted
      # through an active Website's authorization.
      expected = "https://data.culturecreates.com/databus/culture-creates/footlight/#{artifact}/#{version}/#{download_file}"
      unless group == "footlight" && download_url == expected &&
          [artifact, version, download_file].all? { |value| safe_artifact_segment?(value) }
        raise Distillator::PublicationPolicy::Denied.new(:artifact, "Databus artifact, version and download URL must agree")
      end
      publisher = 'https://graph.culturecreates.com/id/footlight'
      HTTParty.post(artsdata_databus_api_url,
      query: {
        publisher: publisher,
        group: group,
        artifact: artifact,
        version: version,
        downloadUrl: download_url,
        downloadFile: download_file,
        reportCallbackUrl: report_callback_url,
        shacl: shacl_file
      }
      )
    end
  end

  def self.safe_artifact_segment?(value)
    value.is_a?(String) && value.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/) && !value.include?("..")
  end

  # old approach to delete
  # def self.request_minting(publisher:, download_url:, mint_class: 'Event',  report_callback_url:)
  #   # TODO: add schacl_file?

  #   HTTParty.post(artsdata_databus_api_url,
  #     query: {
  #       publisher: publisher,
  #       downloadUrl: download_url,
  #       kNumber: k_number,
  #       mintClass: mint_class,
  #       reportCallbackUrl: report_callback_url
  #     } 
  #   )
  # end
  # def self.artsdata_minting_api_url
  #   if Rails.env.development?  || Rails.env.test?
  #     "http://localhost:#{ARTSDATA_API_PORT}/mint"
  #   else
  #     'http://api.artsdata.ca/mint'
  #   end
  # end

  def self.artsdata_databus_api_url
    if Rails.env.development?  || Rails.env.test?
      "http://localhost:#{ARTSDATA_API_PORT}/databus"
    else
      'http://api.artsdata.ca/databus'
    end
  end



end
