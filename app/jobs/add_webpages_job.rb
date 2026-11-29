# Add new Webpages based on statements for Class ResourceList
class AddWebpagesJob < ApplicationJob
  queue_as :default

  RDF_CLASS_LABEL = ResourceLists::DiscoveryClass::LABEL
  DATA_ONLY_CLASS = ResourceLists::DiscoveryClass::DATA_ONLY
  URI_LIST_LABEL = 'URI List'
  WEBPAGE_URL_LIST_LABEL = 'Webpage URL List'
  InvalidResourceListError = Class.new(StandardError)

  def perform(webpage_id_or_url, selected_only: false, refresh_new: true, expected_discovery: nil, monitoring_observation: nil, verified_pairing_run_id: nil)
    webpages = Webpage.includes(:website)
    webpage = if webpage_id_or_url.is_a?(Integer)
      webpages.find_by(id: webpage_id_or_url)
    else
      # Older jobs carry only a URL. Never choose between websites for them.
      matches = webpages.where(url: webpage_id_or_url).limit(2).to_a
      if matches.size > 1
        raise InvalidResourceListError, "ResourceList URL matches multiple webpages. Queue discovery from the intended website."
      end
      matches.first
    end
    return unless webpage

    class_statements = webpage.statements.joins(source: :property).where(properties: { label: RDF_CLASS_LABEL })
      .includes(source: :property)
    discovery = ResourceLists::DiscoveryClass.resolve(class_statements, website_id: webpage.website_id, class_names: RdfsClass.pluck(:name))
    if discovery.reason
      raise_invalid_resource_list!(webpage: webpage, error: discovery.reason, field: RDF_CLASS_LABEL)
    end
    if discovery.warning
      logger.warn(event: "resource_list.configuration_warning", reason: discovery.warning,
        webpage_id: webpage.id, website_id: webpage.website_id)
    end
    if discovery.class_name == DATA_ONLY_CLASS
      logger.info(event: "resource_list.discovery_skipped", reason: "data_only", webpage_id: webpage.id, website_id: webpage.website_id)
      return
    end

    rdfs_class_name = discovery.class_name
    # Strict sites can only import Event URLs from a verified, unchanged
    # bilingual snapshot. Verification is never based on stored RDF identity.
    target_website = webpage.discovery_target_website || webpage.website
    strict_audit = nil
    if rdfs_class_name == "Event" && target_website.strict_pairing_verification?
      run = PairingVerificationRun.find_by(id: verified_pairing_run_id, website_id: target_website.id,
        status: "verified")
      raise InvalidResourceListError, "Strict pairing requires a verified bilingual Dates snapshot" unless run
      strict_audit = ResourceLists::StoredPairingAudit.call(website: target_website)
      audit = strict_audit
      sources = Source.joins(:property).where(website_id: target_website.id,
        selected: true, properties: { label: "Dates",
          rdfs_class_id: RdfsClass.find_by(name: "Event")&.id })
        .where(language: ["en", "fr", ""]).includes(:property).order(:id).to_a
      digest = ResourceLists::StrictPairingVerification.snapshot_digest(
        website: target_website, audit: audit, sources: sources)
      latest = PairingVerificationRun.latest_for(target_website)
      unless latest&.id == run.id && digest == run.snapshot_digest &&
          Array(run.details["list_ids"]).include?(webpage.id) && run.created_at >= 48.hours.ago
        raise InvalidResourceListError, "Strict verification expired or inventory changed; awaiting re-verification"
      end
    end
    statements = webpage.statements.includes(source: :property)
    if selected_only
      statements = statements.joins(:source).where(selected_individual: true, sources: { selected: true, website_id: webpage.website_id })
    end
    statements_by_label = statements.group_by { |statement| statement.source.property.label }

    rdf_uris = parse_json_array!(
      statements_by_label[URI_LIST_LABEL]&.last&.cache,
      label: URI_LIST_LABEL,
      webpage: webpage
    )
    urls = parse_json_array!(
      statements_by_label[WEBPAGE_URL_LIST_LABEL]&.last&.cache,
      label: WEBPAGE_URL_LIST_LABEL,
      webpage: webpage
    )

    validate_resource_list!(
      webpage: webpage,
      rdf_uris: rdf_uris,
      urls: urls
    )

    rdfs_class = RdfsClass.find_by!(name: rdfs_class_name)
    created_pages = []
    linked = false

    Webpage.transaction do
      webpage = Webpage.lock.find(webpage.id)
      linked = rdfs_class_name == "Event" && webpage.discovery_target_website_id.present?
      target = linked ? webpage.discovery_target_website : webpage.website
      # A passing verification covers correspondence, not a license to
      # overwrite existing identities. Recheck current pair ownership under
      # locks before the ResourceList can create any Event pages.
      validate_strict_pairs!(audit: strict_audit, target: target, event_class: rdfs_class) if strict_audit
      if expected_discovery && (rdfs_class_name != "Event" || target.id != expected_discovery.fetch(:website_id) ||
          expected_discovery.fetch(:contents_digest) != Distillator::TransitionEventInventory.list_digest(urls, rdf_uris))
        raise InvalidResourceListError, "ResourceList destination or contents changed during discovery"
      end

      urls.each_with_index do |webpage_url, index|
        existing = Webpage.lock.find_by(url: webpage_url, website: target)
        # A ResourceList's proposed URI is only used for a NEW Webpage.
        # Existing ones retain their stored identity, including when a
        # bilingual QA copy uses a different URI List key.
        if existing && (existing.rdfs_class_id != rdfs_class.id || existing.language != webpage.language)
          raise InvalidResourceListError, "Existing URL has a different RDF class or language"
        end
        if target.test_copy_of_website_id.present?
          expected_prefix = "http://kg.footlight.io/resource/#{target.seedurl}_"
          identity = existing ? existing.rdf_uri : rdf_uris[index]
          unless identity.is_a?(String) && identity.start_with?(expected_prefix)
            raise InvalidResourceListError, "QA ResourceList contains RDF URIs outside the copied website namespace"
          end
        end
        next if existing

        created_pages << Webpage.create!(
          url: webpage_url,
          rdf_uri: rdf_uris[index],
          language: webpage.language,
          rdfs_class: rdfs_class,
          website: target
        )
      end
    end

    if monitoring_observation
      digest = Distillator::TransitionEventInventory.list_digest(urls, rdf_uris) if rdfs_class_name == "Event"
      Monitoring::ResourceListRefresh.imported(webpage, monitoring_observation, contents_digest: digest)
    end
    return created_pages.map(&:id) unless refresh_new

    created_pages.each { |page| RefreshWebpageJob.perform_later(page.id) }
  rescue StandardError => error
    if monitoring_observation
      Monitoring::ResourceListRefresh.failed(webpage, scheduled_at: Time.iso8601(monitoring_observation.fetch(:scheduled_at)),
        phase: :import, error: error)
    end
    raise
  end

  private

  def validate_strict_pairs!(audit:, target:, event_class:)
    pairs = audit.keyed&.rows
    unless pairs.present? && pairs.all? { |row| row[:status] == "candidate_pair" &&
        row[:en].one? && row[:fr].one? }
      raise InvalidResourceListError, "Strict pairing inventory changed or has conflicting RDF identities"
    end

    pair_urls = pairs.flat_map { |row| [row[:en].first[:url], row[:fr].first[:url]] }
    existing = Webpage.where(website: target, url: pair_urls).lock.to_a.index_by(&:url)
    pairs.each do |row|
      urls = [row[:en].first[:url], row[:fr].first[:url]]
      pages = urls.map { |url| existing[url] }
      pages.each_with_index do |page, index|
        next unless page
        expected_language = index.zero? ? "en" : "fr"
        if page.language != expected_language || page.rdfs_class_id != event_class.id
          raise InvalidResourceListError, "Strict pairing URL has incorrect Event class or language"
        end
      end
      identities = pages.compact.map(&:rdf_uri).uniq
      raise InvalidResourceListError, "Existing EN/FR RDF identities conflict" if identities.size > 1
      next if identities.empty?

      identity = identities.first
      if pages.any?(&:nil?) && row[:key] != identity
        raise InvalidResourceListError, "Missing counterpart cannot be minted with a different existing RDF identity"
      end
      if Webpage.where(website: target, rdf_uri: identity).where.not(url: urls).exists?
        raise InvalidResourceListError, "Strict pairing RDF identity belongs to another URL"
      end
    end
  end

  def parse_json_array!(raw_value, label:, webpage:)
    parsed = JSON.parse(raw_value.to_s)
    return parsed if parsed.is_a?(Array)

    raise_invalid_resource_list!(
      webpage: webpage,
      error: "#{label} must be a JSON array",
      field: label
    )
  rescue JSON::ParserError => e
    raise_invalid_resource_list!(
      webpage: webpage,
      error: "#{label} is not valid JSON: #{e.message}",
      field: label
    )
  end

  def validate_resource_list!(webpage:, rdf_uris:, urls:)
    if rdf_uris.count != urls.count
      raise_invalid_resource_list!(
        webpage: webpage,
        rdf_uris_count: rdf_uris.count,
        urls_count: urls.count,
        error: "URI count does not match URL count",
        field: URI_LIST_LABEL
      )
    end
  end

  def raise_invalid_resource_list!(webpage:, error:, field:, rdf_uris_count: nil, urls_count: nil)
    logger.error(
      resource_list_context(
        webpage: webpage,
        rdf_uris_count: rdf_uris_count,
        urls_count: urls_count
      ).merge(
        event: "resource_list.invalid",
        field: field,
        error: error
      )
    )
    raise InvalidResourceListError, error
  end

  def resource_list_context(webpage:, rdf_uris_count: nil, urls_count: nil)
    {
      webpage_id: webpage&.id,
      website_id: webpage&.website_id,
      resource_list_url: webpage&.url,
      rdf_uris_count: rdf_uris_count,
      urls_count: urls_count
    }
  end
end
