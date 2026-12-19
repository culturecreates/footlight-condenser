require "digest"

class ExportGraphToDatabus
  def self.export_events(seedurl, root_url, refresh_cycle_id: nil, **authorization)
    site = Website.find_by(seedurl: seedurl)
    # Preserve the QA-specific rejection even when the environment is blocked.
    raise ArgumentError, "Artsdata publishing is disabled for QA website copies" if site&.test_copy_of_website_id.present?
    Distillator::PublicationPolicy.authorize_delivery!(site, **authorization)
    if refresh_cycle_id
      cycle = Distillator::RefreshCycle.find_by(id: refresh_cycle_id, website_id: site.id, status: "exporting", operation_kind: "publish")
      raise ArgumentError, "Publication context changed" unless cycle && cycle.root_url == root_url
    end

    # Preserve eligibility and conversion isolation. The manifest reports
    # actual emitted nodes, not a count inferred from a successful job.
    ineligible = []
    exclusions = []
    publishable = EventsController.new.publishable_events(seedurl) do |uri|
      ineligible << uri
    end
    event_dump = JsonldGenerator.dump_events(publishable) do |uri, error|
      receipt = { rdf_uri: uri, stage: "conversion", error_class: error.class.name, reason: error.message.to_s.first(500) }
      exclusions << receipt
      Rails.logger.warn(event: "publication.event_excluded", seedurl: seedurl, **receipt)
      yield receipt if block_given?
    end
    event_nodes = JSON.parse(event_dump)
    other_entities = ResourcesController.new.other_entities(seedurl)
    dump = (event_nodes + JSON.parse(JsonldGenerator.dump_resources_besides_events(other_entities))).to_json
    emitted = emitted_event_ids(event_nodes)

    helpers = ApplicationController.helpers
    file = helpers.make_databus_file(seedurl)
    artifact = helpers.make_databus_artifact(seedurl)
    group = helpers.make_databus_group
    version = helpers.make_databus_version
    download_url = helpers.make_databus_download_url(seedurl, version)
    dataset_uri = "http://kg.artsdata.ca/databus/culture-creates/#{group}/#{artifact}/#{version}#Dataset"
    publication = Distillator::Publication.create!(website: site, refresh_cycle_id: refresh_cycle_id, artifact: artifact,
      version: version, dataset_uri: dataset_uri, download_url: download_url, sha256: Digest::SHA256.hexdigest(dump),
      byte_size: dump.bytesize, eligible_event_count: publishable.uniq.size, conversion_exclusion_count: exclusions.size,
      emitted_event_node_count: emitted.size, local_outcomes: {
        ineligible_root_rdf_ids: ineligible.map(&:to_s).uniq.sort,
        conversion_exclusions: exclusions.map { |row| row.slice(:rdf_uri, :error_class) }
      })

    stage = "s3_upload"
    result = save_on_s3(jsonld: dump, artifact: artifact, version: version, file: file, **authorization)
    unless result && !result.is_a?(Exception)
      publication.update!(failure_stage: stage)
      return result
    end
    publication.update!(stored_at: Time.current)

    # Databus storage serves public exports. Keep unpublished identities and
    # detailed findings in Condenser; the public sidecar contains only
    # emitted identities/counts and the exact payload checksum.
    # A sidecar outage must not stop independently authorized delivery.
    manifest = { schema_version: 1, dataset_uri: dataset_uri, sha256: publication.sha256, byte_size: publication.byte_size,
      eligible_root_count: publication.eligible_event_count, ineligible_root_count: ineligible.uniq.size,
      conversion_exclusion_count: publication.conversion_exclusion_count,
      emitted_event_rdf_ids: emitted, emitted_event_node_count: emitted.size }
    stage = "manifest_storage"
    store_manifest(publication, manifest, **authorization)

    stage = "databus_submission"
    publication.update!(submission_attempted_at: Time.current)
    result = add_to_databus(group: group, artifact: artifact, download_url: download_url, download_file: file, version: version,
      report_callback_url: publication.callback_url(root_url), **authorization)
    code = result.respond_to?(:code) ? result.code.to_i : nil
    accepted = code && code.between?(200, 299)
    body = result.respond_to?(:parsed_response) ? result.parsed_response : nil
    returned_dataset = body.is_a?(Hash) ? body["dataset"] : nil
    if accepted && returned_dataset.present? && returned_dataset != dataset_uri
      publication.update!(submission_http_code: code, failure_stage: "dataset_identity_mismatch")
      raise ArgumentError, "Databus returned a different publication identity"
    end
    publication.update!(submission_http_code: code, submission_accepted_at: accepted ? Time.current : nil,
      registration_confirmed_at: accepted && returned_dataset == dataset_uri ? Time.current : nil,
      failure_stage: accepted ? nil : stage)
    result
  rescue StandardError
    publication&.update!(failure_stage: publication.failure_stage || stage || "preparation")
    raise
  end

  def self.store_manifest(publication, manifest, **authorization)
    result = save_on_s3(jsonld: JSON.generate(manifest), artifact: publication.artifact, version: publication.version,
      file: Distillator::Publication::MANIFEST_FILE, **authorization)
    if result && !result.is_a?(Exception)
      publication.update!(manifest_stored_at: Time.current)
    else
      publication.update!(manifest_error: result ? result.class.name : "NoUploadReceipt")
    end
  rescue Distillator::PublicationPolicy::Denied
    raise
  rescue StandardError => error
    publication.update!(manifest_error: error.class.name)
    Rails.logger.warn(event: "publication.manifest_failed", publication_id: publication.id, error_class: error.class.name)
  end
  private_class_method :store_manifest

  # The existing JSON-LD generator emits expanded RDF nodes. Count all Event
  # and EventSeries nodes, including generated performances; do not equate
  # that count with the number of independently eligible root Events.
  def self.emitted_event_ids(nodes)
    nodes.filter_map do |node|
      next unless node.is_a?(Hash) && node["@id"].is_a?(String)
      types = Array(node["@type"])
      node["@id"] if types.any? { |type| type.is_a?(String) && type.match?(%r{\Ahttps?://schema\.org/(?:[A-Za-z]+Event|Event|EventSeries)\z}) }
    end.uniq.sort
  end
  private_class_method :emitted_event_ids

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
        cache_control: 'max-age=0',
        if_none_match: '*'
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
      unless group == "footlight" && download_url == expected && download_file != Distillator::Publication::MANIFEST_FILE &&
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
