# frozen_string_literal: true

module ResourceLists
  # Execute the existing DSL without saving Statements. This is not a sandbox
  # for trusted Ruby instructions. Known POST steps are refused after library
  # expansion; all primary-page extractions use the normal page render policy.
  class DiagnosticExtraction
    Invalid = Class.new(ArgumentError)

    def self.validate!(source, allow_manual: true)
      steps = Dsl::LibraryExpander.call(source.algorithm_value.to_s).fetch(:steps)
      kinds = steps.map { |step| step.partition("=").first }
      raise Invalid, "POST-based DSL is not eligible for read-only verification" if kinds.include?("post_url")
      if !allow_manual && (steps.empty? || kinds.include?("manual"))
        raise Invalid, "Manual or empty Dates sources cannot be independently extracted"
      end
      steps
    rescue Dsl::LibraryExpander::Error => error
      raise Invalid, error.message
    end

    def self.page_fetch(webpage, source: nil)
      sources = Statements::RefreshWebpageStatementsService.sources_for_webpage(
        webpage, default_language: webpage.website.default_language)
      Statements::PageFetch.new(render_js: source&.render_js? || sources.any?(&:render_js?), scrape_options: {})
    end

    def self.call(webpage:, source:, page_fetch: nil, allow_manual: true, helper: nil, scrape_options: {}, fetch_mode: :internal, rl_urls: nil)
      steps = validate!(source, allow_manual: allow_manual)
      helper ||= StatementsHelper.build_refresh_proxy(cookies: {})
      # Pin expansion so a concurrent library edit cannot introduce a POST
      # between validation and execution. Normal DSL instruction semantics stay intact.
      helper.run_dsl(algorithm: steps.join(";"), render_js: source.render_js,
        language: source.language, url: webpage.url, scrape_options: scrape_options.merge(rl_urls.nil? ? {} : { rl_urls: rl_urls }).merge({
          website: webpage.website, website_id: webpage.website_id, mode: fetch_mode,
          json_post: false, page_fetch: page_fetch || self.page_fetch(webpage, source: source)
        }))
    end
  end
end
