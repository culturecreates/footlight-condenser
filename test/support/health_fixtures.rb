module HealthFixtures
  def build_health_site
    travel_to Time.zone.local(2026, 12, 2, 12)
    @site = Website.create!(name: "Health source", seedurl: "health-source", default_language: "fr",
      schedule_every_days: 1, schedule_time: Time.current, last_refresh: Time.current)
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
    @date_property = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "http://schema.org/startDate")
    @title_property = Property.create!(rdfs_class: @event_class, label: "Title", uri: "http://schema.org/name")
    @location_property = Property.create!(rdfs_class: @event_class, label: "Location", uri: "http://schema.org/location")
    @sources = [@date_property, @title_property, @location_property].index_with do |property|
      @site.sources.create!(property: property, selected: true, language: "", algorithm_value: "manual=unused")
    end
  end

  def health_event(n, rdf_uri: nil, language: "fr", dates: true, location: true, pending: false)
    page = @site.webpages.create!(url: "https://example.org/#{language}/event-#{n}", language: language,
      rdf_uri: rdf_uri || "footlight:health-source_event-#{n}", rdfs_class: @event_class, resource_list_identity_pending: pending)
    values = { @title_property => "Event #{n}" }
    values[@date_property] = '["2027-05-01T20:00:00-04:00"]' if dates
    values[@location_property] = '["Venue","Place",["Venue","https://example.org/venue"]]' if location
    values.each do |property, cache|
      page.statements.create!(source: @sources.fetch(property), status: "ok", selected_individual: true,
        cache: cache, cache_refreshed: Time.current)
    end
    page
  end

  def health_inventory(urls, age: 5.minutes, digest: nil, diagnostic: false)
    snapshot = ResourceLists::DiscoverySnapshot.new(website_id: @site.id,
      configuration_digest: digest || ResourceLists::DiscoveryConfiguration.digest(@site),
      pages: [{ webpage_id: 0, language: "fr", status: "passed", fetch: { result: "ok", http_status: 200, usage: "fetched", source_fetched_at: (Time.current - age).iso8601(6) },
        results: { "Webpage URL List" => { values: urls }, "URI List" => { values: urls.map { |url| "urn:proposal:#{url}" } } } }],
      proofs: [{ status: "complete" }]).to_h
    klass = diagnostic ? ResourceListTestRun : ResourceListRefreshRun
    klass.create!(website: @site, status: diagnostic ? "passed" : "imported", completed_at: Time.current - age,
      details: { snapshot: snapshot })
  end

  def confirm_health_history(page)
    @site.resource_list_exclusions.create!(url: page.url, language: page.language, reason: "past_event",
      configuration_digest: ResourceLists::DiscoveryConfiguration.digest(@site), checked_at: Time.current,
      retry_at: 7.days.from_now, evidence: { past_event: { kind: "site_past_event_marker" } })
  end
end
