module Distillator
  class RefreshRunner
    DEFAULT_SCRAPE_OPTIONS = { force_scrape_every_hrs: 1 }.freeze

    def self.call(webpage:, refresh_helper:, scrape_options: {})
      target = webpage.discovery_target_website || webpage.website
      if webpage.rdfs_class.name == "ResourceList" && target.coordinated_resource_list_refresh? && ResourceLists::DiscoveryClass.coordinated_event_list?(webpage)
        ResourceLists::CoordinatedRefresh.call(website: target)
        return []
      end
      unless webpage.resource_list_refresh_requested_at
        return Statements::RefreshWebpageStatementsService.new(refresh_helper: refresh_helper).call(
          webpage: webpage, default_language: webpage.website.default_language, scrape_options: normalized_scrape_options(scrape_options), operational: true)
      end
      service_class = Statements::RefreshWebpageStatementsService
      sources = service_class.sources_for_webpage(webpage, default_language: webpage.website.default_language)
      selected = service_class.operational_sources_for_webpage(webpage, default_language: webpage.website.default_language, sources: sources)
      required = service_class.required_sources_for_webpage(webpage, selected)
      primary = required.presence || selected.presence || service_class.pending_evidence_sources_for_webpage(webpage,
        default_language: webpage.website.default_language, sources: sources)
      page_fetch = Statements::PageFetch.new(render_js: primary.any?(&:render_js?), scrape_options: scrape_options)
      service = service_class.new(refresh_helper: refresh_helper)
      result = service.call(
        webpage: webpage,
        default_language: webpage.website.default_language,
        scrape_options: normalized_scrape_options(scrape_options), page_fetch: page_fetch, sources: sources, operational: true
      )
      if webpage.resource_list_refresh_requested_at
        # Prefer selected acquisition evidence; if selected DSLs did not
        # fetch any document, the independent evidence fetch may supply it.
        document = page_fetch
        document = service.evidence_page_fetch || page_fetch unless page_fetch.result || page_fetch.last_response
        evidence = ResourceLists::EventDatesProbe.document_evidence(website: webpage.website, url: webpage.url, language: webpage.language,
          response: document.result || document.last_response, response_url: document.result ? webpage.url : document.last_url)
        webpage.update!(resource_list_fetch_evidence: evidence)
      end
      result
    end

    def self.normalized_scrape_options(scrape_options)
      options = scrape_options.respond_to?(:to_h) ? scrape_options.to_h.symbolize_keys : {}
      DEFAULT_SCRAPE_OPTIONS.merge(options.compact)
    end
  end
end
