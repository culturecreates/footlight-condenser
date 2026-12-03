# frozen_string_literal: true

require "uri"

module ResourceLists
  # Read-only diagnostic of configured ResourceList Sources. Extraction happens
  # in memory; no Statement refresh, pairing approval or AddWebpages is called.
  class GroupTest
    MAX_LISTS = 25
    MAX_ITEMS = 500
    MAX_VALUE_BYTES = 1_024
    REQUIRED_LABELS = ["Webpage URL List", "URI List", "RDF Class"].freeze
    OPTIONAL_LABELS = ["Pairing Key List"].freeze
    Result = Struct.new(:status, :details, keyword_init: true)

    def self.call(website:, extractor: nil, dynamic_lists: nil)
      return dynamic_result(website, dynamic_lists || website.resource_list_refresh_plan) if !dynamic_lists.nil? || (extractor.nil? && website.coordinated_resource_list_refresh?)
      new(website: website, extractor: extractor).call
    end

    def self.dynamic_result(website, dynamic_lists)
      plan = DynamicDiscoveryPlan.parse(website: website, raw: dynamic_lists)
      snapshot = DynamicDiscovery.call(website: website, plan: plan).to_h
      pages = snapshot.fetch("pages")
      comparison = DiagnosticPairingPreview.for_collection(website: website, pages: pages, snapshot: snapshot) if plan.pages.map(&:language).uniq.sort == %w[en fr]
      passed = snapshot["status"] == "complete_capture"
      source_statuses = pages.flat_map { |page| page.fetch("results").values.map { |value| value["status"] } }
      extraction = if source_statuses.include?("failed")
        "failed"
      elsif source_statuses.empty? || source_statuses.include?("not_evaluated")
        "inconclusive"
      else
        "passed"
      end
      pairing = if comparison
        comparison.status == "comparison_ready" && comparison.rows.any? && comparison.rows.all? { |row| row[:status] == "candidate_pair" && row[:en].one? && row[:fr].one? } ? "candidate_alignment" : "inconclusive"
      else
        plan.pages.map(&:language).uniq.sort == %w[en fr] ? "inconclusive" : "not_applicable"
      end
      pairing_details = { status: pairing, issues: [] }
      if comparison
        pairing_details[:candidate_pairs] = comparison.rows.count { |row| row[:status] == "candidate_pair" }
        pairing_details[:en_unmatched_count] = comparison.rows.count { |row| row[:en].any? && row[:fr].empty? }
        pairing_details[:fr_unmatched_count] = comparison.rows.count { |row| row[:fr].any? && row[:en].empty? }
        pairing_details[:issues] << "EN/FR candidates require pairing review" unless pairing == "candidate_alignment"
      end
      Result.new(status: passed ? "passed" : "failed", details: {
        pages: pages, errors: snapshot.fetch("errors"), snapshot: snapshot,
        configuration_digest: snapshot["configuration_digest"],
        verdicts: { extraction: extraction, discovery: snapshot["status"],
          pairing: pairing, vetting: "pending", import: "not_authorized" },
        pairing: pairing_details,
        page_count: pages.size, discovered_urls: snapshot.fetch("candidates").size,
        sources_passed: pages.sum { |page| page.fetch("results").values.count { |value| value["status"] == "passed" } },
        sources_total: pages.sum { |page| page.fetch("results").size },
        scope: "Bounded configured traversal; identity proposals require independent pairing and import authorization",
        import_authorized: false
      })
    end

    def initialize(website:, extractor: nil)
      @website = website
      @custom_extractor = !extractor.nil?
      @extractor = extractor || method(:extract_live)
    end

    def call
      fingerprint = DiscoveryConfiguration.digest(@website)
      pages = @website.webpages.joins(:rdfs_class).where(rdfs_classes: { name: "ResourceList" })
        .order(:language, :id).limit(MAX_LISTS + 1).to_a
      return failed("No configured ResourceList webpages") if pages.empty?
      return failed("Too many ResourceList webpages (max #{MAX_LISTS})") if pages.size > MAX_LISTS

      statements = Statement.joins(source: [:property])
        .where(webpage_id: pages.map(&:id), selected_individual: true, sources: { selected: true, website_id: @website.id })
        .where(properties: { label: REQUIRED_LABELS + OPTIONAL_LABELS })
        .includes(source: :property).to_a.group_by(&:webpage_id)
      output = []
      errors = []
      seen_urls = {}
      seen_keys_by_language = {}
      pages.each do |page|
        grouped = statements.fetch(page.id, []).group_by { |stat| stat.source.property.label }
        results = {}
        shared_fetch = DiagnosticExtraction.page_fetch(page)
        (REQUIRED_LABELS + OPTIONAL_LABELS).each do |label|
          matches = grouped.fetch(label, [])
          next if OPTIONAL_LABELS.include?(label) && matches.empty?
          if matches.size != 1
            errors << "Page ##{page.id}: expected one selected #{label}, found #{matches.size}"
            results[label] = { status: "failed", errors: ["Expected exactly one selected Source"] }
            next
          end
          stat = matches.first
          if stat.manual?
            # A fixed RDF Class declaration can legitimately have a protected
            # Statement. Confirm its selected Source and saved value agree,
            # using the same contract as the actual ResourceList importer.
            if label == "RDF Class" && stat.source.algorithm_value.to_s.strip.start_with?("manual=")
              resolved = DiscoveryClass.resolve([stat], website_id: page.website_id,
                class_names: RdfsClass.pluck(:name))
              if resolved.reason.nil?
                results[label] = { source_id: stat.source_id, statement_id: stat.id,
                  status: "passed", count: 1, values: [resolved.class_name],
                  origin: "validated_static_configuration" }
                next
              end
              message = "Invalid fixed RDF Class: #{resolved.reason}"
            else
              message = "Manual Statement override prevents a live test"
            end
            errors << "Page ##{page.id} #{label}: #{message}"
            results[label] = { source_id: stat.source_id, statement_id: stat.id, status: "failed",
              errors: [message] }
            next
          end

          begin
            # URL and URI Sources share one read-only fetch. The URI shortcut
            # consumes the newly extracted URL array, never a stored cache.
            instructions = DiagnosticExtraction.validate!(stat.source)
            needs_urls = instructions.include?("%%RL-URL%%")
            raise ArgumentError, "%%RL-URL%% only valid in URI or Pairing Key List" if needs_urls && !["URI List", "Pairing Key List"].include?(label)
            urls = results.dig("Webpage URL List", :values) if needs_urls
            raise ArgumentError, "ResourceList URL extraction must pass first" if needs_urls && !urls
            extracted = if needs_urls && !@custom_extractor
              DiagnosticExtraction.call(webpage: page, source: stat.source, page_fetch: shared_fetch, rl_urls: urls)
            else
              @extractor.call(page, stat.source, shared_fetch)
            end
            values = DiscoveryValues.normalize(extracted, label: label, website: @website)
            check_existing_identities!(urls, values) if needs_urls && label == "URI List"
            results[label] = { source_id: stat.source_id, statement_id: stat.id,
              status: "passed", count: values.size, values: values }
          rescue StandardError => error
            message = Distillator::PhantomjsRedaction.new(nil).call(error.message.to_s).first(400)
            errors << "Page ##{page.id} #{label}: #{message}"
            results[label] = { source_id: stat.source_id, statement_id: stat.id, status: "failed",
              errors: [message] }
          end
        end

        page_errors = []
        # Count and validate URL/URI observations independently of RDF Class.
        # A failed unrelated Source must not turn eight extracted URLs into zero.
        urls = results.dig("Webpage URL List", :values)
        uris = results.dig("URI List", :values)
        if urls
          urls.each do |url|
            page_errors << "Duplicate URL in different positions/pages: #{url}" if seen_urls.key?(url)
            seen_urls[url] = true
          end
        end
        if uris
          uris.each do |uri|
            language_key = [page.language, uri]
            page_errors << "Repeated URI within #{page.language} inventory: #{uri}" if seen_keys_by_language.key?(language_key)
            seen_keys_by_language[language_key] = true
          end
        end
        if urls && uris && urls.size != uris.size
          page_errors << "Page ##{page.id}: URL List has #{urls.size}, URI List has #{uris.size} items"
        end
        pairing_keys = results.dig("Pairing Key List", :values)
        if urls && pairing_keys && urls.size != pairing_keys.size
          page_errors << "Page ##{page.id}: Pairing Key List has #{pairing_keys.size} items for #{urls.size} URLs"
        end
        rdf_class = results.dig("RDF Class", :values)
        if rdf_class && rdf_class != ["Event"]
          page_errors << "Page ##{page.id}: RDF Class must identify Event for Event discovery"
        end
        errors.concat(page_errors)
        output << { webpage_id: page.id, language: page.language, url: page.url,
          results: results, errors: page_errors,
          status: (results.values.all? { |v| v[:status] == "passed" } && page_errors.empty? ? "passed" : "failed") }
      end

      # Pairing is a separate verdict. Different EN/FR inventories do not
      # invalidate extraction; they require pairing review instead.
      languages = output.map { |page| page[:language] }.uniq
      pairing = { status: "not_applicable", issues: [] }
      if languages.include?("en") && languages.include?("fr")
        keys = %w[en fr].to_h do |language|
          [language, output.select { |page| page[:language] == language }.flat_map do |page|
            page.dig(:results, "Pairing Key List", :values) || page.dig(:results, "URI List", :values) || []
          end]
        end
        en_keys, fr_keys = keys.values_at("en", "fr")
        pairing[:status] = "inconclusive"
        if en_keys.any? && fr_keys.any?
          en_only = (en_keys - fr_keys).uniq.sort
          fr_only = (fr_keys - en_keys).uniq.sort
          pairing[:candidate_pairs] = (en_keys & fr_keys).uniq.size
          pairing[:en_unmatched_count] = en_only.size
          pairing[:fr_unmatched_count] = fr_only.size
          pairing[:en_unmatched_sample] = en_only.first(10)
          pairing[:fr_unmatched_sample] = fr_only.first(10)
          pairing[:issues] << "EN/FR keys differ; inspect unmatched items in Check pairing" if
            en_only.any? || fr_only.any?
          pairing[:status] = "candidate_alignment" if pairing[:issues].empty? && errors.empty?
        else
          pairing[:issues] << "Missing EN or FR URI extraction"
        end
      end

      errors << "Configuration changed during diagnostic extraction; repeat the test" unless
        DiscoveryConfiguration.digest(@website) == fingerprint
      status = errors.empty? ? "passed" : "failed"
      verdicts = { extraction: status, discovery: "unverified",
        pairing: pairing[:status], vetting: "pending", import: "not_authorized" }
      Result.new(status: status, details: {
        pages: output, errors: errors.uniq, pairing: pairing, verdicts: verdicts, page_count: pages.size,
        sources_passed: output.sum { |p| p[:results].values.count { |v| v[:status] == "passed" } },
        sources_total: output.sum { |p| p[:results].size },
        discovered_urls: seen_urls.size,
        scope: "Read-only live extraction of configured pages; pagination completeness and bilingual Dates not verified",
        import_authorized: false, configuration_digest: fingerprint
      })
    end

    private

    def failed(message)
      Result.new(status: "failed", details: { pages: [], errors: [message],
        pairing: { status: "inconclusive", issues: [] }, verdicts: {
          extraction: "failed", discovery: "unverified", pairing: "inconclusive",
          vetting: "pending", import: "not_authorized" },
        page_count: 0, sources_passed: 0, sources_total: 0, discovered_urls: 0,
        import_authorized: false })
    end

    # Existing Event identities must never be silently replaced by newly
    # generated slugs, even in a diagnostic-only run.
    def check_existing_identities!(urls, uris)
      return unless urls.is_a?(Array) && urls.size == uris.size

      existing = @website.webpages.joins(:rdfs_class)
        .where(url: urls, rdfs_classes: { name: "Event" }).pluck(:url, :rdf_uri)
      by_url = existing.group_by(&:first)
      urls.each_with_index do |url, index|
        candidates = by_url.fetch(url, []).map(&:last).uniq
        next if candidates.empty?

        generated = uris.fetch(index).sub(/\Afootlight:/, "http://kg.footlight.io/resource/")
        unless candidates.one? && candidates.first.sub(/\Afootlight:/, "http://kg.footlight.io/resource/") == generated
          raise ArgumentError, "RDF identity mismatch for existing Event #{url}; preserve the existing URI algorithm"
        end
      end
    end

    # An existing Event Webpage's RDF URI is a stable identity, not a value
    # to regenerate from the latest URL slug. This is a diagnostic-only guard;
    # URLs not yet imported remain subject to normal discovery and review.
    def check_existing_identities!(urls, uris)
      return unless urls.is_a?(Array) && urls.size == uris.size

      existing = @website.webpages.joins(:rdfs_class)
        .where(url: urls, rdfs_classes: { name: "Event" }).pluck(:url, :rdf_uri)
      by_url = existing.group_by(&:first)
      urls.each_with_index do |url, index|
        candidates = by_url.fetch(url, []).map(&:last).uniq
        next if candidates.empty?

        generated = uris.fetch(index).sub(/\Afootlight:/, "http://kg.footlight.io/resource/")
        unless candidates.one? && candidates.first == generated
          raise ArgumentError, "RDF identity mismatch for existing Event #{url}; preserve the existing URI algorithm"
        end
      end
    end

    def extract_live(page, source, shared_fetch)
      DiagnosticExtraction.call(webpage: page, source: source, page_fetch: shared_fetch)
    end
  end
end
