# frozen_string_literal: true

module Dsl
  module Tracing
    class TraceFormatter
    MAX_STRING_LENGTH = 200
    ARRAY_SAMPLE_SIZE = 5
    MAX_UI_EVENTS = 20
    MAX_SESSION_BYTES = 2000

    class << self
      def normalize(raw_events)
        return [] unless raw_events.is_a?(Array)

        raw_events.map do |evt|
          evt = evt.symbolize_keys

          {
            step: evt[:step],
            type: evt[:type],
            code: evt[:code],
            input_preview: evt[:input_preview] || [],
            output_preview: evt[:output_preview] || [],
            input_full: evt.fetch(:input_full) { evt[:input_preview] },
            output_full: evt.fetch(:output_full) { evt[:output_preview] },
            probe: evt[:probe],
            url_before: evt[:url_before].to_s,
            url_after: evt[:url_after].to_s,
            duration_ms: evt[:duration_ms] || 0,
            error_class: evt[:error_class],
            error_message: evt[:error_message],
            wringer: evt[:wringer]
          }.tap { |event| event[:library] = evt[:library] if evt[:library].present? }
        end
      end

      def for_session_v2(trace)
        return { version: 2, initial: { state: nil, url: nil }, urls: [], steps: [] } unless trace.is_a?(Array)

        normalized = trace.each_with_index.map do |event, index|
          normalize_event_for_session(event, index)
        end

        attempts = [
          {
            code_limit: 40,
            error_code_limit: 120,
            output_limit: 80,
            initial_limit: 80,
            include_duration: true
          },
          {
            code_limit: 40,
            error_code_limit: 120,
            output_limit: 40,
            initial_limit: 40,
            include_duration: false
          },
          {
            code_limit: 20,
            error_code_limit: 80,
            output_limit: 20,
            initial_limit: 20,
            include_duration: false
          }
        ]

        attempts.each_with_index do |options, index|
          compact = build_session_v2(normalized, **options)
          return compact if serialized_size(compact) <= MAX_SESSION_BYTES

          next unless index.zero?

          Rails.logger.warn("[DSL TRACE] v2 trace exceeded session budget; trimming non-critical fields")
        end

        minimal = minimal_session_v2(normalized)
        return minimal if serialized_size(minimal) <= MAX_SESSION_BYTES

        Rails.logger.warn("[DSL TRACE] v2 trace still exceeded session budget after minimal fallback; omitting trace details")
        omitted_session_v2
      end

      def for_session(trace)
        return { version: 1, urls: [], events: [] } unless trace.is_a?(Array)

        urls = []
        events = trace.each_with_index.map do |event, index|
          compact_event_for_session(event, urls, index)
        end

        compact = { version: 1, urls: urls, events: events }
        return compact if serialized_size(compact) <= MAX_SESSION_BYTES

        Rails.logger.warn("[DSL TRACE] Compact trace exceeded session budget; trimming non-critical fields")

        reduced_events = events.map do |event|
          reduced = event.dup
          unless reduced.key?(:e)
            reduced.delete(:i)
            reduced.delete(:o)
            reduced.delete(:d)
          end
          reduced[:c] = truncate_str(reduced[:c], 40) if reduced.key?(:c)
          reduced
        end

        compact = { version: 1, urls: urls, events: reduced_events }
        return compact if serialized_size(compact) <= MAX_SESSION_BYTES

        final_events = reduced_events.map do |event|
          final = event.dup
          final[:c] = truncate_str(final[:c], 20) if final.key?(:c) && !final.key?(:e)
          final
        end

        { version: 1, urls: urls, events: final_events }
      end

      def for_ui(trace)
        return [] unless trace.is_a?(Array)

        formatted = trace.map do |event|
          formatted_event = format_event(event)

          if formatted_event.nil?
            Rails.logger.warn("[DSL TRACE] Dropped malformed event: #{event.inspect}")
          end

          formatted_event
        end.compact
        limit_for_session(formatted)
      end

      def format_event(event)
        raw = event.respond_to?(:to_h) ? event.to_h : event
        return nil unless raw.is_a?(Hash)

        payload = raw.with_indifferent_access
        error_text = [format_value(payload[:error_class]), format_value(payload[:error_message])].compact.join(": ").presence

        {
          step: payload[:step],
          type: format_value(payload[:type]),
          code: format_value(payload[:code]),
          input: format_value(first_present(payload, :input, :input_preview)),
          output: format_value(first_present(payload, :output, :output_preview)),
          error: error_text,
          url_before: format_value(payload[:url_before]),
          url_after: format_value(payload[:url_after]),
          duration_ms: payload[:duration_ms]
        }
      rescue StandardError => e
        Rails.logger.debug { "[DSL] skipped malformed trace event: #{e.class}: #{e.message}" }
        nil
      end

      def format_value(value)
        return nil if value.nil?

        case value
        when Exception
          truncate_str(value.message.to_s)
        when Array
          sample = value.first(ARRAY_SAMPLE_SIZE).map { |entry| format_value(entry) }
          truncate_str("[Array size=#{value.size}, sample=#{sample.inspect}]")
        when String
          truncate_str(value)
        when Hash
          truncate_str(value.inspect)
        else
          truncate_str(value.inspect)
        end
      rescue StandardError
        truncate_str(value.to_s)
      end

      def truncate_str(str, max = MAX_STRING_LENGTH)
        string = str.to_s
        return string if string.length <= max

        "#{string[0, max]}..."
      end

      private

      def normalize_event_for_session(event, fallback_step_index)
        raw = event.respond_to?(:to_h) ? event.to_h : event
        payload = raw.is_a?(Hash) ? raw.with_indifferent_access : {}

        normalized = {
          step: payload[:step].nil? ? fallback_step_index + 1 : payload[:step],
          type: payload[:type].nil? ? nil : payload[:type].to_s,
          code: payload[:code].nil? ? nil : payload[:code].to_s,
          input: summarize_for_session(payload.fetch(:input_full) { first_present(payload, :input, :input_preview) }, max: 120),
          probe: normalize_probe_for_session(payload[:probe]),
          wringer: normalize_wringer_for_session(payload[:wringer]),
          url_before: normalize_session_url(payload[:url_before]),
          url_after: normalize_session_url(payload[:url_after]),
          duration_ms: payload[:duration_ms],
          error: session_error_text(payload)
        }
        output_key = %i[output_full output output_preview].find { |key| payload.key?(key) }
        normalized[:output] = summarize_for_session(payload[output_key], max: 120) if output_key
        normalized
      rescue StandardError => e
        Rails.logger.warn("[DSL TRACE] Failed to normalize trace event for session: #{e.class}: #{e.message}")
        {
          step: fallback_step_index + 1,
          type: nil,
          code: nil,
          input: nil,
          output: nil,
          url_before: nil,
          url_after: nil,
          duration_ms: nil,
          error: "Trace normalization error: #{e.class}"
        }
      end

      def build_session_v2(normalized, code_limit:, error_code_limit:, output_limit:, initial_limit:, include_duration:)
        first = normalized.first || {}
        initial_state = truncate_summary(first[:input], initial_limit)
        initial_url = first[:url_before]

        urls = []
        current_url = initial_url

        steps = normalized.map do |event|
          step_payload = {}
          severity = event_severity(event)
          step_payload[:s] = event[:step]
          step_payload[:t] = truncate_str(event[:type], 30) if event[:type].present?

          if event[:code].present?
            code_max = severity == :error ? error_code_limit : code_limit
            step_payload[:c] = truncate_str(event[:code], code_max)

            if severity != :ok
              step_payload[:cf] = truncate_str(event[:code], error_code_limit)
            end
          end

          if event.key?(:output)
            step_payload[:o] = truncate_summary(event[:output], output_limit)

            if severity == :error
              step_payload[:of] = truncate_summary(event[:output], output_limit * 2)
            elsif severity == :warning
              step_payload[:of] = step_payload[:o]
            end
          end

          if event[:probe].is_a?(Hash)
            if event[:probe][:skipped]
              step_payload[:p] = { sk: true }
            else
              probe_result = event[:probe][:result] || {}
              step_payload[:p] = {
                st: probe_result[:status],
                x: probe_result[:xpath],
                o: probe_result[:output],
                ok: event[:probe][:ok]
              }.compact
            end
          end

          if event[:wringer].is_a?(Hash)
            step_payload[:w] = {
              i: event[:wringer][:inherited],
              et: event[:wringer][:error_type],
              r: event[:wringer][:retry],
              c: event[:wringer][:cache],
              u: event[:wringer][:unreachable],
              r404: event[:wringer][:received_404],
              se: event[:wringer][:system_error],
              pa: event[:wringer][:policy_action],
              s: event[:wringer][:signals],
              h: event[:wringer][:hints],
              fu: event[:wringer][:final_url],
              rc: event[:wringer][:redirect_chain],
              ct: event[:wringer][:content_type]
            }.compact
          end

          next_url = event[:url_after] || current_url
          if next_url.present? && next_url != current_url
            step_payload[:ua] = url_index_for_session(urls, next_url)
            current_url = next_url
          end

          step_payload[:d] = event[:duration_ms] if include_duration && !event[:duration_ms].nil?
          step_payload[:e] = event[:error] if event[:error].present?

          step_payload
        end

        {
          version: 2,
          initial: { state: initial_state, url: initial_url },
          urls: urls,
          steps: steps
        }
      end

      def minimal_session_v2(normalized)
        last_event = normalized.last || {}
        message = last_event[:error].presence || "Trace omitted: exceeded session budget"

        {
          version: 2,
          initial: { state: nil, url: nil },
          urls: [],
          steps: [
            {
              s: last_event[:step] || normalized.length,
              t: "trace",
              e: truncate_str(message, 160)
            }.compact
          ]
        }
      end

      def omitted_session_v2
        {
          version: 2,
          initial: { state: nil, url: nil },
          urls: [],
          steps: [
            {
              s: 1,
              t: "trace",
              e: "Trace omitted: exceeded session budget"
            }
          ]
        }
      end

      def event_severity(event)
        return :error if event[:error].present?

        output_empty = event.key?(:output) && event[:output].blank?

        probe_used =
          event[:probe].is_a?(Hash) && !event[:probe][:skipped]

        wringer_issue =
          event[:wringer].is_a?(Hash) && (
            event[:wringer][:error_type].present? ||
            event[:wringer][:unreachable] ||
            event[:wringer][:system_error]
          )

        return :warning if output_empty || probe_used || wringer_issue

        :ok
      end

      def normalize_session_url(value)
        return nil if value.nil?

        url = value.to_s
        return nil if url.empty?

        url
      end

      def compact_event_for_session(event, urls, fallback_step_index)
        raw = event.respond_to?(:to_h) ? event.to_h : event
        payload = raw.is_a?(Hash) ? raw.with_indifferent_access : {}

        error_text = session_error_text(payload)
        error_step = error_text.present?
        code_limit = error_step ? 200 : 80

        compact = {}
        compact[:s] = payload[:step].nil? ? fallback_step_index + 1 : payload[:step]

        type = payload[:type]
        compact[:t] = truncate_str(type.to_s, 30) unless type.nil?

        code = payload[:code]
        compact[:c] = truncate_str(code.to_s, code_limit) unless code.nil?

        input_summary = summarize_for_session(first_present(payload, :input, :input_preview))
        compact[:i] = input_summary unless input_summary.nil?

        output_summary = summarize_for_session(first_present(payload, :output, :output_preview))
        compact[:o] = output_summary unless output_summary.nil?

        before_index = url_index_for_session(urls, payload[:url_before])
        compact[:ub] = before_index unless before_index.nil?

        after_index = url_index_for_session(urls, payload[:url_after])
        compact[:ua] = after_index unless after_index.nil?

        duration = payload[:duration_ms]
        compact[:d] = duration unless duration.nil?

        compact[:e] = error_text if error_text.present?

        compact
      rescue StandardError => e
        Rails.logger.warn("[DSL TRACE] Failed to compact trace event: #{e.class}: #{e.message}")
        { s: fallback_step_index + 1, e: "Trace compaction error: #{e.class}" }
      end

      def summarize_for_session(value, max: 80)
        case value
        when nil
          nil
        when Array
          return [] if value.empty?

          sample = value.first(2).map { |entry| truncate_str(entry.blank? ? entry.inspect : entry.to_s, 60) }
          "[#{value.size} #{value.size == 1 ? 'item' : 'items'}: #{sample.join(', ')}]"
        when Hash
          return {} if value.empty?

          key, entry = value.first
          "{#{value.size} #{value.size == 1 ? 'entry' : 'entries'}: #{truncate_str(key.inspect, 30)} => #{truncate_str(entry.inspect, 60)}}"
        else
          truncate_str(value.to_s, max)
        end
      end

      def truncate_summary(value, max)
        value.is_a?(String) ? truncate_str(value, max) : value
      end

      def normalize_probe_for_session(value)
        raw = value.respond_to?(:to_h) ? value.to_h : value
        return { skipped: true } unless raw.is_a?(Hash)

        payload = raw.with_indifferent_access
        return { skipped: true } if payload[:skipped]

        probe_result =
          if payload[:result].is_a?(Hash)
            payload[:result].with_indifferent_access
          else
            payload
          end

        xpath = probe_result[:xpath].to_s
        return { skipped: true } if xpath.blank?

        status = probe_result[:status].to_s
        status = "ok" if status.blank?
        output = Array(probe_result[:output]).compact.map { |entry| truncate_str(entry.to_s, 80) }.first(3)

        {
          result: {
            status: status,
            xpath: truncate_str(xpath, 40),
            output: output
          }.compact,
          ok: payload.key?(:ok) ? payload[:ok] : (status == "ok")
        }.compact
      rescue StandardError
        { skipped: true }
      end

      def normalize_wringer_for_session(value)
        raw = value.respond_to?(:to_h) ? value.to_h : value
        return { inherited: true } unless raw.is_a?(Hash)

        payload = raw.with_indifferent_access
        return { inherited: true } if payload[:inherited]

        signals = compact_wringer_signals(payload)
        hints = compact_wringer_hints(payload)
        final_url = normalize_session_url(payload[:final_url] || signals[:final_url])
        content_type = signals[:content_type].presence

        {
          error_type: truncate_str(payload[:error_type].to_s, 60).presence,
          retry: payload[:retry],
          cache: payload[:cache],
          unreachable: payload[:unreachable],
          received_404: payload[:received_404],
          system_error: payload[:system_error],
          policy_action: truncate_str(payload[:policy_action].to_s, 40).presence,
          content_type: truncate_str(content_type.to_s, 40).presence,
          final_url: final_url,
          redirect_chain: compact_redirect_chain(payload[:redirect_chain]),
          signals: signals.presence,
          hints: hints.presence
        }.compact
      end

      def compact_wringer_signals(payload)
        raw = payload[:signals]
        return {} unless raw.respond_to?(:to_h)

        signals = raw.to_h.with_indifferent_access

        summary = {
          network_status: truncate_str(signals[:network_status].to_s, 30).presence,
          content_type: truncate_str(signals[:content_type].to_s, 40).presence,
          blocking_issue_key: truncate_str(signals[:blocking_issue_key].to_s, 60).presence,
          primary_issue_key: truncate_str(signals[:primary_issue_key].to_s, 60).presence,
          primary_issue_label: truncate_str(signals[:primary_issue_label].to_s, 80).presence,
          final_url: normalize_session_url(signals[:final_url]),
          fetch_backend: truncate_str(signals[:fetch_backend].to_s, 40).presence,
          fetched_body_state: truncate_str(signals[:fetched_body_state].to_s, 30).presence,
          stored_body_state: truncate_str(signals[:stored_body_state].to_s, 30).presence
        }

        if summary[:fetched_body_state].blank? && summary[:stored_body_state].blank?
          derived = compact_body_state(signals)
          summary[:body_state] = derived if derived.present?
        end

        summary.compact
      rescue StandardError
        {}
      end

      def compact_body_state(signals)
        fetched =
          if signals.key?(:fetched_body_present)
            signals[:fetched_body_present] ? "present" : "missing"
          elsif signals.key?(:empty_body)
            signals[:empty_body] ? "empty" : nil
          end

        stored =
          if signals.key?(:stored_body_present)
            signals[:stored_body_present] ? "present" : "missing"
          end

        [fetched, stored].compact.join("/")
      end

      def compact_wringer_hints(payload)
        Array(payload[:hints]).first(2).map do |hint|
          truncate_nested_session_value(hint, max: 60)
        end.compact
      rescue StandardError
        []
      end

      def compact_redirect_chain(value)
        chain = Array(value).compact.map { |entry| normalize_session_url(entry) }.compact
        return nil if chain.empty?

        chain.first(2).map { |entry| truncate_str(entry, 100) }
      rescue StandardError
        nil
      end

      def truncate_nested_session_value(value, max:)
        case value
        when Hash
          value.to_h.each_with_object({}) do |(key, nested), compact|
            compact[truncate_str(key.to_s, 30)] = truncate_nested_session_value(nested, max: max)
          end
        when Array
          value.first(2).map { |entry| truncate_nested_session_value(entry, max: max) }
        else
          truncate_str(value.to_s, max)
        end
      rescue StandardError
        truncate_str(value.to_s, max)
      end

      def session_error_text(payload)
        explicit_error = payload[:error]
        return explicit_error.to_s if explicit_error.present?

        [payload[:error_class], payload[:error_message]].compact.join(": ").presence
      end

      def url_index_for_session(urls, value)
        return nil if value.nil?

        url = value.to_s
        return nil if url.empty?

        existing_index = urls.index(url)
        return existing_index unless existing_index.nil?

        urls << url
        urls.length - 1
      end

      def first_present(hash, *keys)
        keys.each do |key|
          value = hash[key]
          return value unless value.nil?
        end
        nil
      end

      def limit_for_session(events)
        return events if serialized_size(events) <= MAX_SESSION_BYTES

        Rails.logger.warn("[DSL TRACE] Trace too large, truncating fields (not steps)")

        events.map do |e|
          e.merge(
            code: truncate_str(e[:code], 80),
            input: truncate_str(e[:input], 80),
            output: truncate_str(e[:output], 80),
            error: truncate_str(e[:error], 120)
          )
        end
      end

      def serialized_size(payload)
        JSON.generate(payload).bytesize
      rescue StandardError
        payload.to_s.bytesize
      end
    end
    end
  end
end
