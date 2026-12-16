require "digest"
require "json"

module Distillator
  class TransitionFingerprint
    STALE_MESSAGE = "Comparison configuration changed since the last check (source settings or DSL execution contract). Run a new check.".freeze
    def self.call(website)
      full_digest(website, configuration_inputs(website))
    end

    def self.for_validation_history(website, library_version:)
      inputs = configuration_inputs(website)
      [full_digest(website, inputs), digest([inputs, library_version])]
    end

    def self.full_digest(website, inputs)
      # Hash values as well as timestamps: older tables only store whole seconds.
      # Include insertions/deletions and the metadata used to interpret DSL values.
      # Cached-legacy comparisons cannot qualify under the fresh-on-both-sides policy.
      settings = ["fresh_both_page_fetch_v3_active_events", *inputs]
      pages = website.webpages.order(:id).pluck(*page_columns)
      recorded_digest(settings, pages, current_exclusions(website), selection_overrides(website.webpages))
    end

    def self.after_discovery(website, expected_digest:, discovery:)
      columns = page_columns
      id_column = columns.index("id")
      archive_column = columns.index("archive_date")
      settings = ["fresh_both_page_fetch_v3_active_events", *configuration_inputs(website)]
      pages = website.webpages.order(:id).pluck(*columns)
      exclusions = current_exclusions(website)
      added = discovery.added_page_ids.to_set
      previous_dates = discovery.prior_archive_dates
      previous_pages = pages.filter_map do |page|
        id = page[id_column]
        next if added.include?(id)
        next page unless previous_dates.key?(id)

        page.dup.tap { |row| row[archive_column] = previous_dates[id] }
      end
      overrides = selection_overrides(website.webpages)
      previous_overrides = overrides.reject { |id, _| added.include?(id) }
      return unless expected_digest == recorded_digest(settings, previous_pages, exclusions, previous_overrides)

      recorded_digest(settings, pages, exclusions, overrides)
    end

    def self.page_columns
      Webpage.column_names - ["discovery_target_website_id"]
    end

    def self.current_exclusions(website)
      website.transition_exclusions.active.order(:id).pluck(:id, :url, :reason, :source_run_id, :created_at)
    end

    def self.recorded_digest(settings, pages, exclusions, overrides)
      inputs = [*settings, pages, overrides]
      inputs << ["reviewed_transition_exclusions_v1", exclusions] if exclusions.any?
      digest(inputs)
    end

    def self.configuration(website, library_version: self.library_version)
      digest([configuration_inputs(website), library_version])
    end

    def self.library_version
      digest(DslLibraryEntry.order(:id).pluck(:id, :revision))
    end

    def self.event_page(page)
      event_pages([page]).fetch(page.id.to_s)
    end

    def self.event_pages(pages)
      overrides = selection_overrides(Webpage.where(id: pages.map(&:id)))
      columns = %w[url language rdf_uri rdfs_class_id archive_date jsonld_output_id resource_list_identity_pending]
      pages.to_h do |page|
        [page.id.to_s, digest([columns.map { |column| page.attribute_in_database(column) }, overrides.fetch(page.id, [])])]
      end
    end

    # Only effective deviations from the default are fingerprinted. Creating an
    # ordinary default-selected Statement during discovery is not a config edit.
    # Selected manual values are protected coverage, so their status/value matter.
    def self.selection_overrides(pages)
      rows = Statement.joins(:source, :webpage).joins("INNER JOIN websites ON websites.id = webpages.website_id")
        .where(webpage_id: pages.reselect(:id).reorder(nil)).where("sources.website_id = webpages.website_id")
        .where(<<~SQL.squish)
          (statements.selected_individual IS TRUE AND statements.manual IS TRUE)
          OR (statements.selected_individual IS TRUE) IS DISTINCT FROM
            (sources.selected IS TRUE AND NOT (
              webpages.resource_list_identity_pending IS TRUE
              AND COALESCE(sources.language, '') ~ '^[[:space:]]*
      rows.each_with_object({}) do |(page_id, source_id, selected, manual, status, cache, default, language, page_language, pending, default_language), result|
        default_selected = default == true && !(pending && language.blank? && page_language != default_language)
        effective = selected == true
        next if effective == default_selected && !(effective && manual)

        row = [source_id, effective, effective && manual == true]
        row += [status, digest(cache)] if effective && manual
        (result[page_id] ||= []) << row
      end
    end

    def self.configuration_inputs(website)
      settings = website.attributes.slice("seedurl", "default_language", "graph_name")
      discovery = website.attributes.slice("resource_list_refresh_plan", "auto_pair_events", "exclude_past_events")
      settings.merge!(discovery) if discovery.values.any?(&:present?)
      inputs = [["dsl_contract", Dsl::Core::AlgorithmRunner::CONTRACT_VERSION], ["selection_contract", "effective_operational_nonmanual_v1"], settings,
        website.sources.order(:id).pluck(*Source.column_names),
        Property.where(id: website.sources.select(:property_id)).order(:id).pluck(*Property.column_names),
        RdfsClass.order(:id).pluck(:id, :name)]
      if Webpage.where(discovery_target_website_id: website.id).exists?
        inputs << ["linked_discovery", TransitionEventInventory.definition_digest(website.id)]
      end
      inputs
    end

    def self.digest(values)
      Digest::SHA256.hexdigest(JSON.generate(values))
    end

    private_class_method :full_digest, :selection_overrides, :page_columns, :current_exclusions, :recorded_digest, :configuration_inputs, :digest
  end
end

              AND webpages.language IS DISTINCT FROM websites.default_language))
        SQL
        .order("statements.webpage_id", "statements.source_id")
        .pluck("statements.webpage_id", "statements.source_id", "statements.selected_individual", "statements.manual",
          "statements.status", Arel.sql("CASE WHEN statements.selected_individual IS TRUE AND statements.manual IS TRUE THEN statements.cache END"),
          "sources.selected", "sources.language", "webpages.language",
          "webpages.resource_list_identity_pending", "websites.default_language")
      rows.each_with_object({}) do |(page_id, source_id, selected, manual, status, cache, default, language, page_language, pending, default_language), result|
        default_selected = default == true && !(pending && language.blank? && page_language != default_language)
        effective = selected == true
        next if effective == default_selected && !(effective && manual)

        row = [source_id, effective, effective && manual == true]
        row += [status, digest(cache)] if effective && manual
        (result[page_id] ||= []) << row
      end
    end

    def self.configuration_inputs(website)
      settings = website.attributes.slice("seedurl", "default_language", "graph_name")
      discovery = website.attributes.slice("resource_list_refresh_plan", "auto_pair_events", "exclude_past_events")
      settings.merge!(discovery) if discovery.values.any?(&:present?)
      inputs = [["dsl_contract", Dsl::Core::AlgorithmRunner::CONTRACT_VERSION], ["selection_contract", "effective_operational_nonmanual_v1"], settings,
        website.sources.order(:id).pluck(*Source.column_names),
        Property.where(id: website.sources.select(:property_id)).order(:id).pluck(*Property.column_names),
        RdfsClass.order(:id).pluck(:id, :name)]
      if Webpage.where(discovery_target_website_id: website.id).exists?
        inputs << ["linked_discovery", TransitionEventInventory.definition_digest(website.id)]
      end
      inputs
    end

    def self.digest(values)
      Digest::SHA256.hexdigest(JSON.generate(values))
    end

    private_class_method :full_digest, :selection_overrides, :page_columns, :current_exclusions, :recorded_digest, :configuration_inputs, :digest
  end
end
