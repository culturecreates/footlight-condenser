module Statements
  class RefreshWebpageStatementsService
    def self.sources_for_webpage(webpage, default_language: "en", property_ids: nil)
      languages = [webpage.language]
      languages << "" if webpage.language == default_language || webpage.resource_list_identity_pending?

      scoped_property_ids = property_ids_for_class_name(webpage.rdfs_class.name, [])
      if property_ids.present?
        allowed_ids = Array(property_ids).map(&:to_i)
        scoped_property_ids.select! { |property_id| allowed_ids.include?(property_id.to_i) }
      end

      scoped_property_ids.flat_map do |property_id|
        Source.where(website_id: webpage.website_id, language: languages, property_id: property_id)
      end
    end

    # Operational work uses record-level selection. Source defaults apply only
    # before a Statement exists; diagnostics can still request every Source.
    # Do this before constructing PageFetch so an unselected rendered Source
    # cannot change acquisition requirements for selected work.
    def self.operational_sources_for_webpage(webpage, default_language: "en", sources: nil)
      candidates = sources || sources_for_webpage(webpage, default_language: default_language)
      statements = webpage.statements.where(source_id: candidates.map(&:id)).index_by(&:source_id)
      candidates.select do |source|
        statement = statements[source.id]
        if statement
          statement.selected_individual? && !statement.manual?
        else
          source.selected? && !(webpage.resource_list_identity_pending? &&
            source.language.blank? && webpage.language != default_language)
        end
      end
    end

    # A selected-by-default shared Source on a provisional counterpart is
    # intentionally saved unselected. Its value is independent reconciliation
    # evidence, not a publication obligation. Refresh existing evidence too.
    def self.pending_evidence_sources_for_webpage(webpage, default_language: "en", sources: nil)
      return [] unless webpage.resource_list_identity_pending? &&
        webpage.rdfs_class.name == "Event" && webpage.language != default_language

      candidates = sources || sources_for_webpage(webpage, default_language: default_language)
      candidates = candidates.select { |source| source.language.blank? && source.selected? }
      statements = webpage.statements.where(source_id: candidates.map(&:id)).index_by(&:source_id)
      candidates.select do |source|
        statement = statements[source.id]
        statement.nil? || (!statement.selected_individual? && !statement.manual?)
      end
    end

    # Partition acquisition before a selected optional Source can impose its
    # render requirements on mandatory extraction.
    def self.required_sources_for_webpage(webpage, sources)
      sources.reject { |source| OperationalRequirement.optional?(webpage, source) }
    end

    attr_reader :evidence_page_fetch

    def self.property_ids_for_class_name(rdfs_class_name, property_ids)
      class_list = rdfs_class_name.to_s.split(",")
      class_list.each do |class_name|
        rdfs_class = RdfsClass.where(name: class_name).first
        next unless rdfs_class

        rdfs_class.properties.each do |property|
          property_ids << property.id
          if property.value_datatype == "bnode" && property.expected_class != rdfs_class_name
            property_ids_for_class_name(property.expected_class, property_ids)
          end
        end
      end
      property_ids
    end

    def initialize(refresh_helper: ApplicationController.helpers)
      @refresh_helper = refresh_helper
    end

    def call(webpage:, default_language: "en", scrape_options: {}, page_fetch: nil, sources: nil, operational: false)
      error_list = []
      refresh_options = normalized_scrape_options(scrape_options)
      sources ||= self.class.sources_for_webpage(webpage, default_language: default_language)
      @evidence_page_fetch = nil
      evidence_sources = []
      if operational
        candidates = sources
        sources = self.class.operational_sources_for_webpage(webpage, default_language: default_language, sources: candidates)
        evidence_sources = self.class.pending_evidence_sources_for_webpage(webpage, default_language: default_language, sources: candidates) - sources
      end
      required = operational ? self.class.required_sources_for_webpage(webpage, sources) : sources
      optional = sources - required
      primary_sources = required.presence || (optional + evidence_sources)
      refresh_options[:page_fetch] = page_fetch || PageFetch.new(render_js: primary_sources.any?(&:render_js?), scrape_options: refresh_options)

      # Recheck an alternative after the other Location Source has run.
      required_errors = []
      refresh_sources(webpage, default_language, required, refresh_options, error_list,
        operational: operational, required_errors: required_errors)
      required_errors.each do |source, errors|
        if OperationalRequirement.optional?(webpage, source)
          log_optional_failure(webpage, source, errors)
        else
          error_list << { "Property id #{source.property_id}" => errors }
        end
      end
      context = Distillator::Pacing::Context.current
      if optional.any? && !context&.deferral
        optional_fetch = compatible_fetch(optional, refresh_options)
        refresh_sources(webpage, default_language, optional, refresh_options.merge(page_fetch: optional_fetch),
          error_list, optional: true, operational: true, required_errors: late_required_errors = [])
        late_required_errors.each { |source, errors| error_list << { "Property id #{source.property_id}" => errors } }
      end
      # Run after selected work. Evidence-only JS requirements cannot change
      # the selected fetch. Reuse the primary document when compatible.
      context = Distillator::Pacing::Context.current
      if evidence_sources.any? && !context&.deferral
        @evidence_page_fetch = compatible_fetch(evidence_sources, refresh_options)
        refresh_sources(webpage, default_language, evidence_sources,
          refresh_options.merge(page_fetch: @evidence_page_fetch), error_list, evidence_only: true)
      end
      error_list
    end

    private

    def compatible_fetch(sources, refresh_options)
      fetch = refresh_options.fetch(:page_fetch)
      return fetch unless sources.any?(&:render_js?) && !fetch.render_js
      PageFetch.new(render_js: true, scrape_options: refresh_options)
    end

    def log_optional_failure(webpage, source, errors)
      Rails.logger.warn(event: "statement.optional_extraction_failed", webpage_id: webpage.id, source_id: source.id,
        property_id: source.property_id, error: Array(errors).flatten.join("; ").first(500), blocking: false)
    end

    def refresh_sources(webpage, default_language, sources, refresh_options, error_list, evidence_only: false,
      optional: false, operational: false, required_errors: [])
      sources.each do |src|
        nonblocking = false
        stat = Statement.find_or_initialize_by(webpage_id: webpage.id, source_id: src.id)
        if stat.new_record?
          # A DSL manual= literal belongs to its source and does not lock the statement.
          stat.selected_individual = src.selected && !(webpage.resource_list_identity_pending? && src.language.blank? && webpage.language != default_language)
          stat.status = "initial"
          stat.status_origin = "condenser_create"
        end

        next if stat.manual?
        # Selection may have changed since planning; never treat a newly
        # selected Statement as evidence-only.
        next if evidence_only && stat.selected_individual?

        # A Source may have become unselected or required since planning.
        next if operational && !stat.selected_individual? && !evidence_only
        nonblocking = optional && OperationalRequirement.optional?(webpage, src)
        options = refresh_options.dup
        options[:optional_operational] = true if nonblocking
        options[:event_operational] = true if operational && webpage.rdfs_class.name == "Event"
        result = @refresh_helper.refresh_statement_helper(stat, options)
        errors = (Array(result[:errors]) + stat.errors.full_messages).compact.uniq
        stat.update(status: "updated") if src.auto_review && stat.is_initial? && result[:saved] && errors.empty?
        if errors.any?
          if evidence_only
            Rails.logger.warn(event: "resource_list.evidence_extraction_failed", webpage_id: webpage.id, source_id: src.id)
          elsif nonblocking
            log_optional_failure(webpage, src, errors)
          elsif operational
            required_errors << [src, errors]
          else
            error_list << { "Property id #{src.property_id}" => stat.errors.messages.presence || errors }
          end
        end
        # Some transport paths set a deferral without immediately raising.
        if (evidence_only || nonblocking) && (deferred = Distillator::Pacing::Context.current&.deferral)
          raise deferred
        end
      rescue Distillator::Pacing::Deferred => error
        raise unless evidence_only || nonblocking
        # Respect the host restriction, stop further optional/evidence fetches, and
        # leave selected work complete. Do not defer the parent for this
        # optional branch or erase the host cooldown/attempt evidence.
        context = Distillator::Pacing::Context.current
        context.deferral = nil if context
        Rails.logger.warn(event: evidence_only ? "resource_list.evidence_extraction_deferred" : "statement.optional_extraction_deferred",
          webpage_id: webpage.id, source_id: src.id, reason: error.reason)
        break
      rescue StandardError => error
        raise unless evidence_only || nonblocking
        # Content exceptions may be isolated; database/transaction failures
        # must not be disguised as successful optional checks.
        raise if !evidence_only && error.is_a?(ActiveRecord::ActiveRecordError)
        if evidence_only
          Rails.logger.warn(event: "resource_list.evidence_extraction_failed", webpage_id: webpage.id, source_id: src.id, error_class: error.class.name)
        else
          log_optional_failure(webpage, src, [error.class.name, error.message])
        end
      end
    end

    def normalized_scrape_options(scrape_options)
      return {} unless scrape_options.respond_to?(:to_h)

      scrape_options.to_h.symbolize_keys
    end
  end
end
