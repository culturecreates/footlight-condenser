# frozen_string_literal: true

module SourceTests
  # Local saved-Source extraction only. Never use the cache-or-fetch path or
  # the Statement refresh/persistence pipeline. Trusted saved Ruby is not a
  # filesystem sandbox; callers must not expose this to untrusted authors.
  class CachedRun
    Unavailable = Class.new(StandardError)
    LOCAL_STEPS = %w[xpath xpath_sanitize if_xpath unless_xpath css manual time_zone ruby assert_xpath assert_ruby absent_if_xpath].freeze
    MAX_STEPS = 40
    MAX_ALGORITHM_BYTES = 16_000
    MAX_HTML_BYTES = 2_000_000

    # Keep the actual executed code and small typed values; mark larger values
    # explicitly rather than replacing an entire trace with a synthetic error.
    class ReceiptTracer
      attr_reader :events

      def initialize
        @events = []
      end

      def self.capture(value, limit: 700)
        json = JSON.generate(value)
        return { "value" => JSON.parse(json), "complete" => true } if json.bytesize <= limit

        { "preview" => json.byteslice(0, limit).scrub, "complete" => false, "bytes" => json.bytesize,
          "sha256" => Digest::SHA256.hexdigest(json) }
      rescue StandardError
        { "complete" => false, "unavailable" => true }
      end

      def step(step:, type:, code:, input:, output:, input_full: input, output_full: output,
               probe: nil, error: nil, duration_ms: nil, **)
        @events << { step: step, type: type, code: code,
          input: self.class.capture(input_full), output: self.class.capture(output_full),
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

    def self.call(source:, webpage:, expected_fingerprint: nil)
      unless source.persisted? && !source.changed? && webpage.persisted? && !webpage.changed? &&
          source.website_id == webpage.website_id && sample_scope(source).exists?(id: webpage.id)
        raise Unavailable, "Choose a saved webpage of this Source's Website with a compatible resource class"
      end

      algorithm = source.algorithm_value.to_s
      expansion = Dsl::LibraryExpander.call(algorithm)
      steps = expansion.fetch(:steps)
      unless steps.any? && steps.size <= MAX_STEPS && steps.sum(&:bytesize) <= MAX_ALGORITHM_BYTES &&
          steps.all? { |step| LOCAL_STEPS.include?(step.partition("=").first) }
        raise Unavailable, "Cached test supports only bounded local extraction instructions; navigation, API and other external operations are unavailable"
      end
      document = Distillator::CachedDocumentResolver.call(website: webpage.website, url: webpage.url, wringer: nil, local_only: true)
      unless document && document.http_response_code.to_i.between?(200, 299) && document.successful_refresh &&
          document.content.is_a?(String) && document.content.present? && document.content.bytesize <= MAX_HTML_BYTES
        raise Unavailable, "No eligible successful local cached document (or document exceeds the test limit)"
      end
      fingerprint = document.fingerprint
      if expected_fingerprint.present? && expected_fingerprint != fingerprint
        raise Unavailable, "Cached input changed. Reopen the test to accept the new document"
      end

      # Resolve classes before fork. The exact library snapshot is expanded in
      # the parent, not looked up inside a network-isolated child.
      runner_class = Dsl::Core::AlgorithmRunner
      tracer_class = ReceiptTracer
      html = document.content
      url = webpage.url
      render_js = source.render_js
      receipt = EventLifecycle::NoFetchSandbox.call do
        tracer = tracer_class.new
        runner = runner_class.new(url: url, render_js: render_js, tracer: tracer, scrape_options: {})
        runner.define_singleton_method(:fetch_result_for) do |**|
          raise Unavailable, "Cached Source test cannot fetch additional documents"
        end
        raw = runner.run(steps.join(";"), snapshot_html: html)
        aborted = runner.abort_structure?(raw)
        { outcome: aborted ? "aborted" : (raw == [] ? "completed_empty" : "completed"),
          result: tracer_class.capture(raw, limit: 8_000), steps: tracer.events }
      end
      # Library origin is attached to the exact parent-expanded instruction.
      receipt.fetch("steps").each do |event|
        index = event.fetch("step") - 1
        event["library"] = expansion.fetch(:origins).fetch(index).map(&:stringify_keys) if index >= 0
      end
      receipt.merge("source_id" => source.id, "webpage_id" => webpage.id,
        "algorithm_digest" => Digest::SHA256.hexdigest(algorithm),
        "expanded_digest" => Digest::SHA256.hexdigest(JSON.generate(steps)),
        "document_fingerprint" => fingerprint, "document_id" => document.id,
        "document_observed_at" => document.successful_refresh.iso8601,
        "document_namespace" => document.provenance.fetch(:namespace),
        "planned_steps" => steps.size, "recorded_at" => Time.current.iso8601)
    rescue Dsl::LibraryExpander::Error, EventLifecycle::NoFetchSandbox::Unavailable,
           Distillator::CachedDocumentResolver::Unavailable => error
      raise Unavailable, error.message
    end
  end
end
