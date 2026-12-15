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
      sources = Statements::RefreshWebpageStatementsService.operational_sources_for_webpage(webpage, default_language: webpage.website.default_language)
      page_fetch = Statements::PageFetch.new(render_js: sources.any?(&:render_js?), scrape_options: scrape_options)
      result = Statements::RefreshWebpageStatementsService.new(refresh_helper: refresh_helper).call(
        webpage: webpage,
        default_language: webpage.website.default_language,
        scrape_options: normalized_scrape_options(scrape_options), page_fetch: page_fetch, sources: sources, operational: true
      )
      if webpage.resource_list_refresh_requested_at
        evidence = ResourceLists::EventDatesProbe.document_evidence(website: webpage.website, url: webpage.url, language: webpage.language,
          response: page_fetch.result || page_fetch.last_response, response_url: page_fetch.result ? webpage.url : page_fetch.last_url)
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
