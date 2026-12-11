# frozen_string_literal: true

require "digest"
require "json"

module ResourceLists
  # Opt-in collection through existing fetch/cache and snapshot DSL contracts.
  # One primary response per visited page supplies navigation and all Sources.
  # No Statement saves, Event creation, reconciliation or migration qualification.
  class DynamicDiscovery
    MAX_SKEW = 10.minutes
    MAX_RECORDS = 5_000
    SNAPSHOT_STEPS = %w[xpath url_xpath xpath_sanitize if_xpath unless_xpath css ruby manual time_zone %%RL-URL%% uri].freeze
    Invalid = Class.new(ArgumentError)

    def self.call(website:, plan:, fetch_mode: :internal, qa_pacer: nil)
      new(website: website, plan: plan, fetch_mode: fetch_mode, qa_pacer: qa_pacer).call
    end

    def initialize(website:, plan:, fetch_mode:, qa_pacer: nil)
      @website, @plan = website, plan
      @fetch_mode, @qa_pacer = fetch_mode, qa_pacer
      @pages, @proofs, @errors = [], [], []
      @record_count = 0
    end

    def call
      fingerprint = DiscoveryConfiguration.digest(@website)
      @started_at = Time.current
      # Validate and pin every selected Source before the first fetch. A later
      # configuration change discards qualification of the whole snapshot.
      prepared = @plan.pages.to_h { |page| [page.id, prepare_sources(page)] }
      @prepared_source_manifest = prepared_source_manifest(prepared)
      if @plan.pages.map(&:language).uniq.size > 1 &&
          prepared.values.map { |sources| sources.key?("Pairing Key List") }.uniq.size > 1
        raise Invalid, "Pairing Key List must be configured for every active bilingual ResourceList"
      end
      @plan.pages.each do |page|
        begin
          collect(page, prepared.fetch(page.id))
        rescue StandardError => error
          raise unless @fetch_mode.nil?
          @errors << redacted(error)
          break if @qa_pacer&.halt_reason
        end
      end
      @errors << "configuration_changed_during_discovery" unless
        DiscoveryConfiguration.digest(@website) == fingerprint
      @errors << "discovery_time_budget_exceeded" if Time.current - @started_at > MAX_SKEW
      snapshot(fingerprint)
    rescue StandardError => error
      @errors << redacted(error)
      snapshot(fingerprint)
    end

    private

    def snapshot(fingerprint)
      DiscoverySnapshot.new(website_id: @website.id, configuration_digest: fingerprint,
        pages: @pages, proofs: @proofs, errors: @errors, prepared_source_manifest: @prepared_source_manifest)
    end

    # Record the in-memory Source and prepared inputs actually handed to the
    # collector, once per configured list, before pagination and execution.
    # Do not read current Sources after a run or imply every input was evaluated.
    def prepared_source_manifest(prepared)
      entries = prepared.sort_by { |page_id, _| page_id }.flat_map do |page_id, sources|
        sources.sort_by { |label, _| label }.map do |label, entry|
          source = entry[:source]
          algorithm = source&.algorithm_value
          steps = entry[:steps]
          basis = if entry[:preparation_error]
            "preparation_failed"
          elsif entry.key?(:fixed)
            "fixed_class"
          elsif steps
            "prepared_steps"
          else
            "unavailable"
          end
          { "resource_list_webpage_id" => page_id, "role" => label,
            "owner_website_id" => source&.website_id, "source_id" => source&.id,
            "property_id" => source&.property_id, "language" => source&.language,
            "requested_render_js" => source&.render_js, "basis" => basis,
            "algorithm_digest" => (Digest::SHA256.hexdigest(algorithm) unless algorithm.nil?),
            "prepared_steps_digest" => (Digest::SHA256.hexdigest(JSON.generate(steps)) if steps),
            "fixed_value_digest" => (Digest::SHA256.hexdigest(JSON.generate(entry[:fixed])) if entry.key?(:fixed)) }.compact
        end
      end
      manifest = { "version" => 1, "basis" => "prepared_source_inputs",
        "runner_contract" => Dsl::Core::AlgorithmRunner::CONTRACT_VERSION, "entries" => entries }
      manifest.merge("digest" => DiscoverySnapshot.digest_for(manifest))
    end

    def prepare_sources(page)
      dsl_defined = %w[dsl single].include?(@plan.lists.fetch(page.id.to_s)["mode"])
      rows = page.statements.joins(source: :property)
        .where(selected_individual: true, sources: { selected: true, website_id: page.website_id },
          properties: { label: GroupTest::REQUIRED_LABELS + GroupTest::OPTIONAL_LABELS, rdfs_class_id: page.rdfs_class_id }).includes(source: :property).to_a
      rows.select! { |row| row.source.language.blank? || row.source.language == page.language }
      (GroupTest::REQUIRED_LABELS + GroupTest::OPTIONAL_LABELS).filter_map do |label|
        statement = source = nil
        begin
          selected = rows.select { |row| row.source.property.label == label }
          next if GroupTest::OPTIONAL_LABELS.include?(label) && selected.empty?
          raise Invalid, "ResourceList ##{page.id}: expected one selected #{label}" unless selected.one?
          statement = selected.first
          source = statement.source
          raise Invalid, "ResourceList ##{page.id}: #{label} language does not match" unless
            source.language.blank? || source.language == page.language
          if label == "RDF Class" && source.algorithm_value.to_s.strip.start_with?("manual=")
            resolved = DiscoveryClass.resolve([statement], website_id: page.website_id, class_names: RdfsClass.pluck(:name))
            raise Invalid, "ResourceList ##{page.id}: invalid fixed RDF Class (#{resolved.reason})" if resolved.reason
            raise Invalid, "ResourceList ##{page.id}: expected Event discovery" unless resolved.class_name == "Event"
            [label, { source: source, statement_id: statement.id, fixed: ["Event"] }]
          else
            raise Invalid, "ResourceList ##{page.id}: manual Statement override" if statement.manual?
            steps = if dsl_defined && @fetch_mode.nil?
              Dsl::LibraryExpander.call(source.algorithm_value.to_s).fetch(:steps)
            else
              DiagnosticExtraction.validate!(source, allow_manual: false)
            end
            unless dsl_defined || steps.all? { |step| SNAPSHOT_STEPS.include?(step.partition("=").first) }
              raise Invalid, "ResourceList ##{page.id}: multi-document DSL requires explicit dependency support"
            end
            if steps.include?("%%RL-URL%%") && (!["URI List", "Pairing Key List"].include?(label) || steps.first != "%%RL-URL%%")
              raise Invalid, "%%RL-URL%% must begin the URI List or Pairing Key List DSL"
            end
            if steps.any? { |step| step.partition("=").first == "uri" } && label != "URI List"
              raise Invalid, "uri= only valid for URI List"
            end
            if steps.any? { |step| step.partition("=").first == "url_xpath" } && label != "Webpage URL List"
              raise Invalid, "url_xpath= only valid for Webpage URL List"
            end
            [label, { source: source, statement_id: statement.id, steps: steps }]
          end
        rescue StandardError => error
          raise unless label == "URI List" && @fetch_mode.nil?
          [label, { source: source, statement_id: statement&.id, preparation_error: redacted(error) }]
        end
      end.to_h
    end

    # Normal collection runs the existing DSL, including JSON and explicit URL
    # steps, without imposing a second description of the source document.
    def collect_dsl(page, sources, kind: "dsl")
      detail = { webpage_id: page.id, owner_website_id: page.website_id, language: page.language,
        capture_index: 1, url: page.url, status: "failed", terminal: true, errors: [],
        results: sources.to_h { |label, entry| [label, { source_id: entry[:source]&.id, statement_id: entry[:statement_id], status: "not_evaluated" }] } }
      current_label = nil
      fetch = DiagnosticExtraction.page_fetch(page)
      fetch.observe_statement!
      fetch.before_fetch = @qa_pacer&.method(:before_fetch!)
      fetch.after_fetch = lambda do |result|
        @qa_pacer&.observe!(response: result)
        raise Invalid, "Untrusted DSL document; preserve last good lists" if Distillator::PageEvidence.call(body: result[:body]).flagged?
      end
      sources.each do |label, entry|
        current_label = label
        raise Invalid, entry[:preparation_error] if entry[:preparation_error]
        options = { force_scrape: true, page_fetch: fetch }
        options[:rl_urls] = detail[:results].dig("Webpage URL List", :values) if entry[:steps]&.include?("%%RL-URL%%")
        if entry[:steps]&.any? { |step| step.partition("=").first == "uri" }
          options.merge!(website: @website, website_id: @website.id)
        end
        values = entry[:fixed] || runner(page, page.url, render_js: fetch.render_js, options: options).run(entry.fetch(:steps).join(";"))
        values = DiscoveryValues.normalize(values, label: label, website: @website, allow_empty: label != "RDF Class", allow_duplicates: true)
        detail[:results][label].merge!(status: "passed", count: values.size, values: values)
      end
      urls = detail[:results].fetch("Webpage URL List").fetch(:values)
      raise Invalid, "URL and URI counts differ" unless urls.size == detail[:results].dig("URI List", :values)&.size
      if detail[:results].key?("Pairing Key List") && urls.size != detail[:results].dig("Pairing Key List", :values)&.size
        raise Invalid, "URL and Pairing Key List counts differ"
      end
      raise Invalid, "Expected Event RDF Class" unless detail[:results].dig("RDF Class", :values) == ["Event"]
      evidence = fetch.observation.snapshot(result: "saved", recorded_at: Time.current)
      documents = [evidence["primary"], *evidence["dependencies"]].compact
      documents.each do |document|
        value = document.with_indifferent_access
        time = Time.iso8601(value.fetch(:source_fetched_at))
        raise Invalid, "Fresh successful DSL fetch not confirmed" unless value[:result] == "ok" && value[:http_status].to_i.between?(200, 299) &&
          value[:usage] == "fetched" && time >= @started_at - 1.second && time <= Time.current + 1.second
      end
      detail[:fetch] = documents.first || { result: "configured", source_fetched_at: @started_at.iso8601(6) }
      detail[:fetch_provenance] = evidence
      @record_count += urls.size
      raise Invalid, "discovery_record_budget_exceeded" if @record_count > MAX_RECORDS
      detail[:status] = "passed"
      @proofs << { webpage_id: page.id, status: "complete", kind: kind, pages: 1 }
    rescue StandardError => error
      detail[:errors] << redacted(error)
      detail[:results][current_label]&.merge!(status: "failed", errors: [redacted(error)]) if current_label
      raise
    ensure
      @pages << detail
    end

    def collect(page, sources)
      config = @plan.lists.fetch(page.id.to_s)
      return collect_dsl(page, sources, kind: config["mode"]) if %w[dsl single].include?(config["mode"])
      return collect_documents(page, sources, config) if %w[single sitemap_index].include?(config["mode"])
      pagination = NumberedPageURL.build(start_url: page.url, parameter: config.fetch("page_parameter"))
      captures = []
      url = page.url
      config.fetch("max_pages").times do |index|
        capture = capture_page(page, sources, url, index, config, pagination)
        captures << capture
        terminal = capture[:terminal_evidence].present?
        next_url = capture[:next_url]
        break if terminal
        url = next_url
      end
      proof = PaginationCaptureProof.call(start_url: page.url, captures: captures,
        max_pages: config.fetch("max_pages"), max_skew_seconds: MAX_SKEW)
      @proofs << { webpage_id: page.id, status: proof.status, errors: proof.errors,
        digest: proof.digest, pages: proof.urls.size, records: proof.record_count }
      @errors.concat(proof.errors)
    end

    # An index lists documents; the existing URL/URI DSL still extracts Events
    # from each document. Never guess p2/p3 names or recurse into unknown indexes.
    def collect_documents(page, sources, config)
      urls = [page.url]
      if config["mode"] == "sitemap_index"
        fetched = fetch_page(page, sources, page.url)
        validate_document_fetch!(fetched, page.url)
        document = Nokogiri::XML(fetched.fetch(:body)) { |options| options.strict.nonet }
        raise Invalid, "Expected a sitemap index" unless document.root&.name == "sitemapindex" && !document.internal_subset
        urls = document.xpath(config.fetch("sitemap_xpath")).map(&:text).map(&:strip)
        raise Invalid, "Empty, duplicate or oversized sitemap index" unless urls.any? &&
          urls.uniq.size == urls.size && urls.size <= config.fetch("max_pages")
        origin = URI.parse(page.url)
        urls.each do |url|
          uri = URI.parse(url)
          raise Invalid, "Sitemap document changes origin" unless uri.scheme == "https" &&
            uri.host == origin.host && uri.port == origin.port && !uri.userinfo && !uri.fragment
        end
        @proofs << { webpage_id: page.id, status: "complete", kind: "sitemap_index",
          urls: urls, fetch: Statements::FetchProvenance.document(page.url, fetched) }
      end
      urls.each_with_index do |url, index|
        capture_page(page, sources, url, index, config, nil)
      end
      @proofs << { webpage_id: page.id, status: "complete", kind: config.fetch("mode"), pages: urls.size }
    end

    def capture_page(page, sources, url, index, config, pagination)
      detail = { webpage_id: page.id, owner_website_id: page.website_id, language: page.language,
        capture_index: index + 1, url: url, status: "failed", errors: [],
        results: sources.to_h { |label, entry| [label, { source_id: entry[:source]&.id,
          statement_id: entry[:statement_id], status: "not_evaluated" }] } }
      current_label = nil
      raise Invalid, "discovery_time_budget_exceeded" if Time.current - @started_at > MAX_SKEW
      fetched = fetch_page(page, sources, url)
      detail[:fetch] = Statements::FetchProvenance.document(url, fetched).merge(final_url: fetched[:final_url])
      if pagination
        validate_fetch!(fetched, pagination: pagination, number: pagination.first_page + index)
      else
        validate_document_fetch!(fetched, url)
      end
      html = fetched.fetch(:body)
      sources.each do |label, entry|
        current_label = label
        same_run_urls = detail[:results].dig("Webpage URL List", :values) if entry[:steps]&.include?("%%RL-URL%%")
        raise Invalid, "URL Source must pass before URI List dependency" if entry[:steps]&.include?("%%RL-URL%%") && !same_run_urls
        values = entry[:fixed] || execute(entry, page, url, html, rl_urls: same_run_urls)
        values = DiscoveryValues.normalize(values, label: label, website: @website,
          allow_empty: label != "RDF Class", allow_duplicates: true)
        detail[:results][label].merge!(status: "passed", count: values.size, values: values)
      end
      current_label = nil
      urls = detail[:results].fetch("Webpage URL List").fetch(:values)
      keys = detail[:results].fetch("URI List").fetch(:values)
      raise Invalid, "URL and URI counts differ on #{url}" unless urls.size == keys.size
      if detail[:results].key?("Pairing Key List") && urls.size != detail[:results].dig("Pairing Key List", :values)&.size
        raise Invalid, "URL and Pairing Key List counts differ on #{url}"
      end
      raise Invalid, "Expected Event RDF Class on #{url}" unless detail[:results].dig("RDF Class", :values) == ["Event"]
      if pagination
        document = Nokogiri::HTML(html, nil, Encoding::UTF_8.to_s)
        next_url, terminal = navigation(document, url, config, pagination, pagination.first_page + index)
      else
        terminal = true
      end
      raise Invalid, "Empty nonterminal extraction on #{url}" if urls.empty? && !terminal
      @record_count += urls.size
      raise Invalid, "discovery_record_budget_exceeded" if @record_count > MAX_RECORDS
      detail.merge!(status: "passed", terminal: terminal)
      { url: url, next_url: next_url, terminal_evidence: ("verified_no_next_link" if terminal),
        status: "fetched", records: urls.zip(keys), fetched_at: detail[:fetch].fetch(:source_fetched_at) }
    rescue StandardError => error
      message = redacted(error)
      detail[:errors] << message
      detail[:results][current_label].merge!(status: "failed", errors: [message]) if current_label
      raise
    ensure
      @pages << detail
    end

    def fetch_page(page, sources, url)
      render = DiagnosticExtraction.page_fetch(page).render_js || sources.values.any? { |entry| entry[:source].render_js? }
      @qa_pacer&.before_fetch!(url)
      result = runner(page, url, render_js: render, options: { force_scrape: true,
        page_fetch: Statements::PageFetch.new(render_js: render, scrape_options: {}) }).refetch_source
      @qa_pacer&.observe!(response: result)
      result
    end

    def validate_document_fetch!(result, url)
      metadata = result.fetch(:wringer, {}).with_indifferent_access
      time = Time.iso8601(metadata[:source_fetched_at].to_s)
      raise Invalid, "Fresh successful document fetch not confirmed" unless
        result[:status].to_s == "ok" && result[:http_code].to_i.between?(200, 299) &&
        result[:body].is_a?(String) && result[:body].present? && result[:final_url] == url &&
        metadata[:cache_hit] == false && time >= @started_at - 1.second && time <= Time.current + 1.second
    end

    def execute(entry, page, url, html, rl_urls: nil)
      # A linked ResourceList belongs to its Source owner, but event RDF keys
      # belong to the destination Website. Only generated URI shortcuts need
      # this destination context; ordinary Source DSL keeps its owner context.
      generating_uris = entry.fetch(:steps).any? { |step| step.partition("=").first == "uri" }
      opts = rl_urls.nil? ? {} : { rl_urls: rl_urls }
      opts = opts.merge(website: @website, website_id: @website.id) if generating_uris
      source_runner = runner(page, url, render_js: entry[:source].render_js, options: opts)
      source_runner.run(entry.fetch(:steps).join(";"), snapshot_html: html)
    end

    def runner(page, url, render_js:, options: {})
      Dsl::Core::AlgorithmRunner.new(url: url, render_js: render_js, tracer: Dsl::Tracing::NullTracer.new,
        scrape_options: { website: page.website, website_id: page.website_id, mode: @fetch_mode,
          json_post: false }.merge(options))
    end

    def validate_fetch!(result, pagination:, number:)
      metadata = result.fetch(:wringer, {}).with_indifferent_access
      time = Time.iso8601(metadata[:source_fetched_at].to_s)
      unless result[:status].to_s == "ok" && result[:http_code].to_i.between?(200, 299) &&
          result[:body].is_a?(String) && result[:body].present? && metadata[:cache_hit] == false &&
          pagination.matches_page?(result[:final_url], page: number) &&
          time >= @started_at - 1.second && time <= Time.current + 1.second
        raise Invalid, "Fresh successful capture not confirmed for page #{number}"
      end
    rescue ArgumentError => error
      raise if error.is_a?(Invalid)
      raise Invalid, "Fresh fetch timestamp unavailable for page #{number}"
    end

    def navigation(document, url, config, pagination, number)
      matches = document.xpath(config.fetch("next_xpath"))
      terminal = document.xpath(config.fetch("terminal_xpath"))
      unless matches.is_a?(Nokogiri::XML::NodeSet) && terminal.is_a?(Nokogiri::XML::NodeSet) &&
          matches.size <= 1 && matches.all? { |node| node.is_a?(Nokogiri::XML::Attr) && node.name == "href" }
        raise Invalid, "Ambiguous next link or invalid navigation XPath on #{url}"
      end
      value = matches.first&.value
      raise Invalid, "Blank next link on #{url}" if value && value.blank?
      next_url = URI.join(url, value).to_s if value
      raise Invalid, "Next link changes filters, origin or page sequence on #{url}" if next_url &&
        !pagination.matches_page?(next_url, page: number + 1)
      raise Invalid, "Conflicting next and terminal evidence on #{url}" if next_url && terminal.any?
      raise Invalid, "Explicit terminal evidence missing on #{url}" if next_url.nil? && terminal.empty?
      [next_url, terminal.any?]
    end

    def redacted(error)
      Distillator::PhantomjsRedaction.new(nil).call("#{error.class}: #{error.message}").first(600)
    end
  end
end
