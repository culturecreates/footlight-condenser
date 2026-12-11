# frozen_string_literal: true

module SourceTests
  # Local saved or draft DSL extraction using a saved Source configuration.
  # Never use the Statement refresh/persistence pipeline. Trusted Ruby is not a
  # filesystem sandbox; callers must not expose this to untrusted authors.
  class CachedRun
    Unavailable = Class.new(StandardError)
    AcquisitionUnavailable = Class.new(Unavailable)
    SnapshotUnavailable = Class.new(Unavailable)
    LOCAL_STEPS = %w[xpath xpath_sanitize if_xpath unless_xpath css manual time_zone ruby assert_xpath assert_ruby absent_if_xpath url_xpath json accumulate uri %%RL-URL%%].freeze
    MAX_STEPS = 40
    MAX_ALGORITHM_BYTES = 16_000
    MAX_HTML_BYTES = 2_000_000

    # Keep the actual executed code and small typed values; mark larger values
    # explicitly rather than replacing an entire trace with a synthetic error.
    class ReceiptTracer
      attr_reader :events

      # Keep intermediate payloads bounded across the complete diagnostic run,
      # including any ResourceList dependency. Do not raise the sandbox IPC cap.
      MAX_STEP_VALUE_BYTES = 8_000
      STEP_VALUES_BUDGET = 56_000

      def self.step_value_limit(planned_steps)
        [MAX_STEP_VALUE_BYTES, STEP_VALUES_BUDGET / (2 * [planned_steps, 1].max)].min
      end

      def initialize(planned_steps: MAX_STEPS)
        @events = []
        @step_value_limit = self.class.step_value_limit(planned_steps)
      end

      def self.capture(value, limit: 700)
        json = JSON.generate(value)
        return { "value" => JSON.parse(json), "complete" => true } if json.bytesize <= limit

        { "preview" => json.byteslice(0, limit).scrub, "complete" => false, "bytes" => json.bytesize,
          "sha256" => Digest::SHA256.hexdigest(json) }.tap do |state|
          state["collection_count"] = value.size if value.is_a?(Array) || value.is_a?(Hash)
        end
      rescue StandardError
        { "complete" => false, "unavailable" => true }
      end

      def step(step:, type:, code:, input:, output:, input_full: input, output_full: output,
               probe: nil, error: nil, duration_ms: nil, **)
        @events << { step: step, type: type, code: code,
          input: self.class.capture(input_full, limit: @step_value_limit), output: self.class.capture(output_full, limit: @step_value_limit),
          probe: (self.class.capture(probe) if probe.present? && !probe[:skipped]),
          error: (self.class.capture(error.is_a?(Exception) ? { type: error.class.name, message: error.message } : error) if error),
          duration_ms: duration_ms }.compact
      end
    end

    # Match the production property graph, including nested blank-node
    # properties (e.g. Event -> AggregateOffer -> Offer). Both admission
    # and sample selection use this same scope; Website ownership is mandatory.
    def self.sample_scope(source)
      pages = source.website.webpages
      resolver = Statements::RefreshWebpageStatementsService
      class_ids = RdfsClass.where(id: pages.distinct.select(:rdfs_class_id)).pluck(:id, :name).filter_map do |id, name|
        id if resolver.property_ids_for_class_name(name, []).include?(source.property_id)
      end
      pages.where(rdfs_class_id: class_ids)
    end

    def self.local_expansion(source, algorithm: source.algorithm_value.to_s)
      expansion = Dsl::LibraryExpander.call(algorithm)
      steps = expansion.fetch(:steps)
      unsupported = steps.map { |step| step.partition("=").first }.uniq - LOCAL_STEPS
      raise Unavailable, "Cached test cannot execute: #{unsupported.join(', ')} (external operations or missing context)" if unsupported.any?
      unless steps.any? && steps.size <= MAX_STEPS && steps.sum(&:bytesize) <= MAX_ALGORITHM_BYTES
        raise Unavailable, "Cached test requires a non-empty bounded algorithm"
      end
      expansion
    end

    def self.execute_snapshot(runner_class:, expansion:, html:, url:, render_js:, options:, planned_steps: expansion.fetch(:steps).size)
      tracer = ReceiptTracer.new(planned_steps: planned_steps)
      runner = runner_class.new(url: url, render_js: render_js, tracer: tracer, scrape_options: options)
      runner.define_singleton_method(:fetch_result_for) do |**|
        raise Unavailable, "Cached Source test cannot fetch additional documents"
      end
      steps = expansion.fetch(:steps)
      raw = runner.run(steps.join(";"), snapshot_html: html)
      tracer.events.each do |event|
        index = event.fetch(:step) - 1
        if index >= 0
          event[:library] = expansion.fetch(:origins).fetch(index)
          event[:source_slot] = expansion.fetch(:source_slots).fetch(index)
        end
      end
      receipt = { outcome: runner.abort_structure?(raw) ? "aborted" : (raw == [] ? "completed_empty" : "completed"),
        result: ReceiptTracer.capture(raw, limit: 8_000), steps: tracer.events, planned_steps: steps.size,
        expanded_digest: Digest::SHA256.hexdigest(JSON.generate(steps)) }
      [raw, receipt]
    end

    def self.call(source:, webpage:, expected_fingerprint: nil, document_mode: "cached", snapshot_token: nil, retain_document: false, draft_algorithm: nil)
      unless source.persisted? && !source.changed? && webpage.persisted? && !webpage.changed? &&
          source.website_id == webpage.website_id && sample_scope(source).exists?(id: webpage.id)
        raise Unavailable, "Choose a saved webpage of this Source's Website with a compatible resource class"
      end

      saved_algorithm = source.algorithm_value.to_s
      if !draft_algorithm.nil? && (!draft_algorithm.is_a?(String) || draft_algorithm.bytesize > MAX_ALGORITHM_BYTES)
        raise Unavailable, "Draft DSL must be text of at most #{MAX_ALGORITHM_BYTES} bytes"
      end
      algorithm = draft_algorithm.nil? ? saved_algorithm : draft_algorithm
      expansion = local_expansion(source, algorithm: algorithm)
      steps = expansion.fetch(:steps)
      dependency = nil
      dependency_expansion = nil
      if steps.include?("%%RL-URL%%")
        unless webpage.rdfs_class.name == "ResourceList" && source.property.label.in?(["URI List", "Pairing Key List"]) &&
            steps.first == "%%RL-URL%%" && steps.count("%%RL-URL%%") == 1
          raise Unavailable, "%%RL-URL%% must be the first instruction of a ResourceList URI or Pairing Key List Source"
        end
        dependency = ResourceLists::DiagnosticExtraction.url_dependency_statement(webpage: webpage, source: source)
        raise Unavailable, "Exactly one non-manual selected ResourceList URL Source is required" unless dependency
        dependency_expansion = local_expansion(dependency.source)
        dependency_steps = dependency_expansion.fetch(:steps)
        if dependency_steps.any? { |step| %w[manual %%RL-URL%%].include?(step.partition("=").first) }
          raise Unavailable, "ResourceList URL dependency must be an independent non-manual extraction"
        end
        if steps.size + dependency_steps.size > MAX_STEPS || (steps + dependency_steps).sum(&:bytesize) > MAX_ALGORITHM_BYTES
          raise Unavailable, "Combined ResourceList algorithms exceed the cached-test limit"
        end
      end
      observation = if snapshot_token.present?
        DocumentSnapshots.load(snapshot_token, source: source, webpage: webpage)
      else
        render_js_required = document_mode == "fresh" && ResourceLists::DiagnosticExtraction.page_fetch(webpage, source: source).render_js
        observation = DocumentProvider.call(webpage: webpage, source: source, mode: document_mode,
          render_js: render_js_required || dependency&.source&.render_js?)
        observation
      end
      document = observation.document
      fingerprint = document.fingerprint
      if expected_fingerprint.present? && expected_fingerprint != fingerprint
        raise Unavailable, "Cached input changed. Reopen the test to accept the new document"
      end

      snapshot_token ||= DocumentSnapshots.store(observation, source: source, webpage: webpage) if retain_document

      # Resolve classes before fork. The exact library snapshot is expanded in
      # the parent, not looked up inside a network-isolated child.
      runner_class = Dsl::Core::AlgorithmRunner
      html = document.content
      url = webpage.url
      render_js = source.render_js
      seedurl = webpage.website.seedurl
      dependency_render_js = dependency&.source&.render_js
      dependency_source_id = dependency&.source_id
      dependency_statement_id = dependency&.id
      dependency_digest = Digest::SHA256.hexdigest(dependency.source.algorithm_value.to_s) if dependency
      receipt = EventLifecycle::NoFetchSandbox.call do
        options = { seedurl: seedurl }
        dependency_receipt = nil
        planned_steps = steps.size + (dependency_expansion ? dependency_expansion.fetch(:steps).size : 0)
        if dependency_expansion
          urls, dependency_receipt = execute_snapshot(runner_class: runner_class, expansion: dependency_expansion,
            html: html, url: url, render_js: dependency_render_js, options: options, planned_steps: planned_steps)
          dependency_receipt.merge!(source_id: dependency_source_id, statement_id: dependency_statement_id,
            algorithm_digest: dependency_digest)
          unless ResourceLists::DiagnosticExtraction.valid_url_dependency?(urls)
            next({ outcome: "dependency_failed", result: ReceiptTracer.capture(["abort_update",
              { error: "ResourceList URL Source did not produce a valid, unique URL array" }]),
              steps: [], planned_steps: steps.size, dependency: dependency_receipt })
          end
          options = options.merge(rl_urls: urls)
        end
        _, target_receipt = execute_snapshot(runner_class: runner_class, expansion: expansion,
          html: html, url: url, render_js: render_js, options: options, planned_steps: planned_steps)
        target_receipt[:dependency] = dependency_receipt if dependency_receipt
        target_receipt
      end
      receipt.merge("source_id" => source.id, "webpage_id" => webpage.id,
        "algorithm_mode" => algorithm == saved_algorithm ? "saved" : "draft",
        # Match LibraryExpander's raw instruction boundaries, without expanding
        # the saved library again or normalizing whitespace inside instructions.
        "same_saved_instructions" => algorithm.split(";").map(&:strip).reject(&:empty?) == saved_algorithm.split(";").map(&:strip).reject(&:empty?),
        "saved_algorithm_digest" => Digest::SHA256.hexdigest(saved_algorithm),
        "source_updated_at" => source.updated_at&.iso8601(6),
        "algorithm_digest" => Digest::SHA256.hexdigest(algorithm),
        "expanded_digest" => Digest::SHA256.hexdigest(JSON.generate(steps)),
        "document_fingerprint" => fingerprint, "document_id" => document.id,
        "document_mode" => observation.mode, "snapshot_token" => snapshot_token, "document_final_url" => document.final_url,
        "document_observed_at" => document.successful_refresh.iso8601,
        "document_namespace" => document.provenance.fetch(:namespace),
        "planned_steps" => steps.size, "recorded_at" => Time.current.iso8601)
    rescue DocumentSnapshots::Unavailable => error
      raise SnapshotUnavailable, error.message
    rescue DocumentProvider::Unavailable, Distillator::CachedDocumentResolver::Unavailable => error
      raise AcquisitionUnavailable, error.message
    rescue Dsl::LibraryExpander::Error, EventLifecycle::NoFetchSandbox::Unavailable => error
      raise Unavailable, error.message
    end
  end
end
