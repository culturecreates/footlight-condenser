# frozen_string_literal: true
require_relative "generation"
require "fileutils"

module BilingualAcceptance
  # Exercise ordinary discovery/probing/import on a bounded, independently
  # qualified cohort. Expected ownership is an assertion, never a URI DSL input.
  class QaTrial
    def initialize(site:, cache:, probe:, output:, image_key_mode: false)
      @site, @cache, @probe, @output = site, cache, probe, output
      @image_key_mode = image_key_mode
      FileUtils.mkdir_p(@output, mode: 0o700)
    end
    def pages = @site.webpages.event_pages.order(:id).pluck(:id, :rdf_uri, :url, :language, :archive_date)
    def statements = Statement.where(webpage_id: @site.webpages.event_pages).order(:id).pluck(:id, :source_id, :cache, :manual, :status, :selected_individual)
    def call(cohort:, all_pairs:)
      return { "status" => "INCONCLUSIVE", "reason" => "fewer_than_100_independently_verified_pairs", "pairs" => cohort.size } if cohort.size < 100
      @original_pages, @original_statements = pages, statements
      @old_config = @site.reload.attributes
      @old_sources = @site.sources.order(:id).map(&:attributes)
      @cohort = cohort
      baseline_ids = EventsController.new.publishable_events(@site.seedurl).map(&:to_s).sort
      baseline_export = Generation.call(baseline_ids)
      baseline_graph = Graph.new(nodes: baseline_export[:nodes], site: @site.seedurl)
      File.write(File.join(@output, "qa-before-generated.json"), JSON.generate(baseline_export[:nodes]))
      report = { "scope" => "actual_coordinated_import_1_to_2_to_1", "pairs" => cohort.size, "modes" => [] }
      File.write(File.join(@output, "qa-cohort.json"), JSON.pretty_generate(cohort))
      ActiveRecord::Base.transaction(requires_new: true) do
        begin
          prepare_lists
          @site.sources.joins(:property).where(properties: { label: "Dates" }, selected: true).update_all(algorithm_value: ResourceLists::PlaceDesArtsRecipe::DATES_DSL)
          modes = [["en_only", "en", "single"], ["bilingual_fr_default", "fr", "bilingual"], ["fr_only", "fr", "single"], ["bilingual_en_default", "en", "bilingual"], ["reverse_en_only", "en", "single"]]
          modes.each_with_index do |(name, language, mode), index|
            configure(language, mode)
            run = refresh
            stage = { "mode" => name, "run_status" => run.status, "held" => run.details.fetch("held_candidates", {}).size,
              "held_candidates" => run.details.fetch("held_candidates", {}),
              "event_pages" => pages.size, "logical_identities" => pages.map { |r| r[1] }.uniq.size }
            exported_ids = EventsController.new.publishable_events(@site.seedurl).map(&:to_s).sort
            exported = Generation.call(exported_ids)
            File.write(File.join(@output, "qa-#{name}-generated.json"), JSON.generate(exported[:nodes]))
            delta = baseline_graph.compare(Graph.new(nodes: exported[:nodes], site: @site.seedurl))
            File.write(File.join(@output, "qa-#{name}-rdf-differences.json"), JSON.pretty_generate(delta))
            stage["stored_output_preserved"] = delta["status"]
            stage["publishable_identities_preserved"] = exported_ids == baseline_ids
            stage["preexisting_export_failures_unchanged"] = exported[:failures] == baseline_export[:failures]
            stage["generation_failures"] = exported[:failures]
            current = pages
            stage["old_ownership_preserved"] = @original_pages.all? { |row| current.include?(row) }
            stage["old_statements_preserved"] = statements.select { |r| @original_statements.any? { |old| old[0] == r[0] } } == @original_statements
            stage["correct_pairs"] = @cohort.count { |p| @site.webpages.event_pages.where(url: [p["en"], p["fr"]]).pluck(:rdf_uri).uniq == [p["identity"]] && @site.webpages.where(url: p["fr"]).exists? }
            stage["duplicate_identity_languages"] = @site.webpages.event_pages.group(:rdf_uri, :language).having("count(*) > 1").count.size
            expected = index.zero? ? @original_pages.size : @original_pages.size + cohort.size
            before = pages
            repeat_run = refresh
            stage["idempotent"] = pages == before && repeat_run.status.in?(%w[imported imported_with_issues])
            stage["status"] = run.status == "imported" && stage["held"].zero? && stage["old_ownership_preserved"] && stage["old_statements_preserved"] && stage["duplicate_identity_languages"].zero? && stage["event_pages"] == expected && stage["idempotent"] && stage["stored_output_preserved"] == "PASS" && stage["publishable_identities_preserved"] && stage["preexisting_export_failures_unchanged"] && (index.zero? || stage["correct_pairs"] == cohort.size) ? "PASS" : "FAIL"
            report["modes"] << stage
            report["negative_cases"] = negative_cases(all_pairs) if index.zero? && !@image_key_mode
            File.write(File.join(@output, "qa-lifecycle-checkpoint.json"), JSON.pretty_generate(report))
          end
        rescue StandardError => error
          report["error"] = { "class" => error.class.name, "message" => error.message.first(300) }
        ensure
          raise ActiveRecord::Rollback
        end
      end
      report["rollback"] = pages == @original_pages && statements == @original_statements && @site.reload.attributes == @old_config && @site.sources.order(:id).map(&:attributes) == @old_sources ? "PASS" : "FAIL"
      report["status"] = report["modes"].size == 5 && report["modes"].all? { |r| r["status"] == "PASS" } &&
        report["rollback"] == "PASS" && (@image_key_mode || report.dig("negative_cases", "status") == "PASS") ? "PASS" : "FAIL"
      report
    end
    private
    def prepare_lists
      klass = RdfsClass.find_by!(name: "ResourceList")
      original = Website.find(114)
      original.webpages.where(rdfs_class: klass, language: "fr").order(:id).each do |page|
        @site.webpages.create!(url: page.url, language: "fr", rdfs_class: klass, rdf_uri: "footlight:#{@site.seedurl}_qa_list_#{page.id}") unless @site.webpages.where(url: page.url).exists?
      end
      labels = ResourceLists::GroupTest::REQUIRED_LABELS + (@image_key_mode ? ResourceLists::GroupTest::OPTIONAL_LABELS : [])
      labels.each do |label|
        property = Property.joins(:rdfs_class).find_by!(label: label, rdfs_classes: { name: "ResourceList" })
        @site.sources.where(property: property).update_all(selected: false)
        %w[en fr].each do |language|
          algorithm = case label
            when "URI List" then identity_dsl
            when "RDF Class" then 'manual=Event'
            when "Pairing Key List" then image_key_dsl
            else url_dsl(@cohort)
            end
          source = @site.sources.create!(property: property, language: language, selected: true,
            label: (label == "Pairing Key List" ? "Image" : nil), algorithm_value: algorithm)
          @site.webpages.where(rdfs_class: klass, language: language).each do |page|
            page.statements.create!(source: source, selected_individual: true, status: "ok", cache: label == "RDF Class" ? "Event" : "[]")
          end
        end
      end
    end
    def url_dsl(pairs)
      urls = pairs.flat_map { |p| p.values_at("en", "fr") }
      "xpath=//loc;ruby=$array.select { |url| #{urls.inspect}.include?(url) }"
    end
    # This Source computes one key per extracted URL from its actual sitemap
    # row. The expected candidate CSV is not used to derive image identities.
    def image_key_dsl
      <<~'DSL'.strip
        %%RL-URL%%
        ;url=$url
        ;ruby=document = Nokogiri::XML(@html) { |options| options.strict.nonet }
          $array.map { |url|
            node = document.xpath("//*[local-name()='url']").find { |item| item.at_xpath("./*[local-name()='loc']")&.text == url }
            images = node ? node.xpath("./*[local-name()='image']/*[local-name()='loc']").map(&:text).map(&:strip).reject(&:empty?).uniq.sort : []
            images.empty? ? "" : "image-set:#{Digest::SHA256.hexdigest(JSON.generate(images))}"
          }
      DSL
    end

    def identity_dsl(swaps = {})
      <<~DSL.strip
        %%RL-URL%%
        ;url=$url
        ;ruby=document = Nokogiri::XML(@html) { |options| options.strict.nonet }
          $array.map { |url|
            node = document.xpath("//*[local-name()='url']").find { |item| item.at_xpath("./*[local-name()='loc']")&.text == url }
            english = node&.at_xpath("./*[local-name()='link' and namespace-uri()='http://www.w3.org/1999/xhtml' and @hreflang='en-ca']/@href")&.value
            english = #{swaps.inspect}.fetch(url, english)
            raise 'Missing publisher-declared English sitemap relationship' if english.to_s.empty?
            owner = Webpage.find_by(website_id: #{@site.id}, language: 'en', url: english)
            raise 'Existing English Event owner absent' unless owner && owner.rdfs_class.name == 'Event'
            owner.rdf_uri
          }
      DSL
    end
    def configure(language, mode)
      lists = Distillator::TransitionEventInventory.list_pages(@site.id).to_a
      @site.update!(default_language: language, auto_pair_events: mode == "bilingual", exclude_past_events: true,
        resource_list_refresh_plan: lists.to_h { |p| [p.id.to_s, { "mode" => "single" }] }.merge("__language_mode" => mode))
    end
    def refresh
      run = nil
      25.times do
        ActiveRecord::Base.transaction(requires_new: true) { run = ResourceLists::CoordinatedRefresh.call(website: @site, probe: @probe) }
        ActiveJob::Base.queue_adapter.enqueued_jobs.clear
        break unless run.status == "awaiting_dates"
      end
      run
    end
    # Discovery must retain even unpaired pages as provisional Event owners.
    # A rejected correspondence may acquire pages, but cannot change an
    # existing owner or promote a held URL to a publishable RDF identity.
    def negative_page_integrity(before:, after:, urls:, holds:, pending:)
      original_ids = before.to_h { |row| [row.first, true] }
      added = after.reject { |row| original_ids.key?(row.first) }
      {
        "existing_page_rows_preserved" => before.all? { |row| after.include?(row) },
        "only_held_pages_acquired" => added.all? { |row| urls.include?(row[2]) && holds.key?(row[2]) },
        "acquired_pages_provisional" => added.all? do |id, rdf_uri, url, _language, _archive_date|
          pending[id] == true && rdf_uri == "urn:footlight:acquisition:#{@site.id}:#{Digest::SHA256.hexdigest(url)}"
        end,
        "acquired_page_count" => added.size
      }
    end
    def negative_cases(all_pairs)
      collisions = @cohort.group_by { |p| p.dig("en_dates", "fingerprint") }.values.find { |g| g.size > 1 }
      undated = all_pairs.find { |p| p["link_status"] == "verified_reciprocal_links" && !p["positive_past_marker"] && p.dig("en_dates", "dates_status") && p.dig("fr_dates", "dates_status") }
      return { "status" => "INCONCLUSIVE", "reason" => "real_same_date_collision_or_undated_evidence_missing" } unless collisions && undated
      outcome = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        first, second = collisions.first(2)
        urls = [first, second, undated].flat_map { |p| p.values_at("en", "fr") }
        @site.sources.joins(:property).where(selected: true, properties: { label: "Webpage URL List" }).update_all(algorithm_value: url_dsl([first, second, undated]))
        @site.sources.joins(:property).where(selected: true, language: "fr", properties: { label: "URI List" }).update_all(algorithm_value: identity_dsl({ first["fr"] => second["en"], second["fr"] => first["en"] }))
        configure("fr", "bilingual")
        before_pages, before_statements = pages, statements
        run = refresh
        holds = run.details.fetch("held_candidates", {})
        after_pages = pages
        before_ids = before_pages.to_h { |row| [row.first, true] }
        acquired_ids = after_pages.filter_map { |row| row.first unless before_ids.key?(row.first) }
        pending = @site.webpages.where(id: acquired_ids).pluck(:id, :resource_list_identity_pending).to_h
        integrity = negative_page_integrity(before: before_pages, after: after_pages, urls: urls, holds: holds, pending: pending)
        outcome = { "same_date_wrong_pairs_held" => urls.first(4).all? { |url| holds[url].to_s.include?("language alternatives") },
          "undated_pair_held" => urls.last(2).all? { |url| holds.key?(url) },
          "unknown_dates_not_excluded" => @site.resource_list_exclusions.where(url: urls.last(2)).none?,
          "existing_statement_rows_preserved" => before_statements.all? { |row| statements.include?(row) },
          **integrity, "held_count" => holds.size }
        outcome["status"] = outcome.except("held_count", "acquired_page_count").values.all?(true) ? "PASS" : "FAIL"
        raise ActiveRecord::Rollback
      end
      @site.reload
      outcome
    end
  end
end
