# frozen_string_literal: true

module EventLifecycle
  # Reuse the existing extraction and Dates formatter inside the OS boundary.
  # Library expansion happens before fork, so child code needs no DB access.
  class SavedDocumentEvaluator
    LOCAL_STEPS = %w[xpath xpath_sanitize if_xpath unless_xpath css time_zone ruby].freeze
    Invalid = Class.new(ArgumentError)

    def self.expand(algorithm)
      expanded = Dsl::LibraryExpander.call(algorithm.to_s)
      steps = expanded.fetch(:steps)
      raise Invalid, "Saved-document DSL requires supported local extraction steps" if steps.empty? ||
        steps.any? { |step| !LOCAL_STEPS.include?(step.partition("=").first) }
      expanded.merge(digest: Digest::SHA256.hexdigest(JSON.generate(expanded)))
    end

    def self.call(html:, url:, dates:, marker:, property:, webpage:)
      # Resolve autoloads and model attributes before inherited sockets close.
      runner_class = Dsl::Core::AlgorithmRunner
      tracer_class = Dsl::Tracing::NullTracer
      helper = StatementsHelper.build_refresh_proxy(cookies: {})
      datatype = property.value_datatype
      raise Invalid, "Dates Source has an unsupported datatype" unless [nil, "", "xsd:date", "xsd:dateTime"].include?(datatype)
      NoFetchSandbox.call do
        run = ->(steps) do
          runner_class.new(url: url, render_js: false, tracer: tracer_class.new, scrape_options: {})
            .run(steps.join(";"), snapshot_html: html)
        end
        raw = run.call(dates.fetch(:steps))
        raise Invalid, "Dates extraction failed" if raw.nil? || (raw.is_a?(Array) && raw.first == "abort_update")
        values = if raw == []
          []
        else
          parsed = ResourceLists::SavedEventDates.parse(JSON.generate(helper.format_datatype(raw, property, webpage)))
          raise Invalid, "Invalid saved Event Dates" unless parsed && parsed[:date_count] <= ResourceLists::StrictPairingVerification::MAX_DATES
          parsed.fetch(:date_values)
        end
        observations = marker ? run.call(marker.fetch(:steps)) : []
        observations = [observations] if observations.is_a?(String)
        raise Invalid, "Invalid publisher marker observation" unless observations.is_a?(Array) && observations.size <= 100 &&
          observations.all? { |value| value.is_a?(String) && value.bytesize <= 1000 }
        { dates: values, raw_dates: raw, marker_values: observations }
      end
    rescue Dsl::LibraryExpander::Error => error
      raise Invalid, error.message
    end

    def self.observe(html:, url:, algorithm:)
      expanded = expand(algorithm)
      runner_class = Dsl::Core::AlgorithmRunner
      tracer_class = Dsl::Tracing::NullTracer
      values = NoFetchSandbox.call do
        runner_class.new(url: url, render_js: false, tracer: tracer_class.new, scrape_options: {})
          .run(expanded.fetch(:steps).join(";"), snapshot_html: html)
      end
      values = [values] if values.is_a?(String)
      raise Invalid, "Invalid publisher observation" unless values.is_a?(Array) && values.size <= 100 &&
        values.all? { |value| value.is_a?(String) && value.bytesize <= 1000 }
      { values: values, dsl_digest: expanded.fetch(:digest) }
    end
  end
end
