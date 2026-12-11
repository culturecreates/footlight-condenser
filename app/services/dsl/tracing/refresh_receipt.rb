# frozen_string_literal: true

module Dsl
  module Tracing
    # Adapter from actual production refresh events to the diagnostic pipeline
    # receipt format. Never re-execute DSL or infer a save from its output.
    class RefreshReceipt
      MAX_STEPS = 40
      VALUE_BYTES = 8_000
      CODE_BYTES = 16_000

      def self.build(statement:, result:)
        capture = SourceTests::CachedRun::ReceiptTracer
        events = Array(result[:trace])
        selected = events.first(MAX_STEPS)
        if events.size > MAX_STEPS
          failure = events.drop(MAX_STEPS).find { |event| event[:error_message].present? || event[:error].present? }
          selected[-1] = failure if failure
        end
        steps = selected.map do |event|
          event = event.with_indifferent_access
          code = event[:code].to_s
          step = { step: event[:step], type: event[:type].to_s, code: code.byteslice(0, CODE_BYTES).scrub,
            code_partial: code.bytesize > CODE_BYTES, duration_ms: event[:duration_ms],
            library: event[:library] }
          %i[input output].each do |field|
            key = [:"#{field}_full", field, :"#{field}_preview"].find { |candidate| event.key?(candidate) }
            if key
              step[field] = capture.capture(event[key], limit: VALUE_BYTES)
              # Preview-only inputs must not be represented as exact values.
              if key == :"#{field}_preview"
                step[field] = { "complete" => false, "preview" => step[field]["value"]&.to_json || step[field]["preview"], "unavailable" => true }
              end
            end
          end
          probe = event[:probe]
          step[:probe] = capture.capture(probe, limit: VALUE_BYTES) if probe.is_a?(Hash) && !probe.with_indifferent_access[:skipped]
          error = event[:error] || event[:error_message]
          step[:error] = capture.capture(error, limit: VALUE_BYTES) if error.present?
          wringer = event[:wringer]
          if wringer.is_a?(Hash) && !wringer.with_indifferent_access[:inherited]
            # No raw headers, URLs, response bodies or credentials.
            signals = wringer.with_indifferent_access
            step[:fetch] = capture.capture(signals.slice(:error_type, :cache, :received_404, :unreachable, :system_error, :policy_action), limit: 700)
          end
          step.compact
        end
        raw = result[:data]
        errors = Array(result[:errors])
        aborted = raw.is_a?(Array) && raw.first == "abort_update"
        extraction = if events.empty?
          "not captured"
        elsif aborted || steps.any? { |step| step[:error] }
          "aborted"
        elsif raw == []
          "completed empty"
        else
          "completed"
        end
        decision = if aborted || errors.any?
          result[:saved] == true ? "saved with reported errors" : "refresh failed"
        elsif result[:saved] == true
          "saved / observation recorded"
        elsif result[:saved] == false
          "not saved"
        else
          "save outcome not reported"
        end
        receipt = { statement_id: statement.id, source_id: statement.source_id, webpage_id: statement.webpage_id,
          captured_at: Time.current.iso8601, outcome: extraction, decision: decision,
          steps: steps, recorded_steps: events.size, omitted_steps: events.size - selected.size,
          result: events.any? ? capture.capture(raw, limit: VALUE_BYTES) : { "complete" => false, "unavailable" => true },
          errors: capture.capture(errors, limit: VALUE_BYTES) }
        if result.key?(:trace_formatted_candidate)
          receipt[:formatted_candidate] = result[:trace_formatted_candidate]
        end
        if result[:saved] == true
          receipt[:saved_value] = capture.capture(statement.attribute_in_database("cache"), limit: VALUE_BYTES)
          receipt[:saved_status] = statement.attribute_in_database("status")
        end
        JSON.parse(JSON.generate(receipt))
      end
    end
  end
end
