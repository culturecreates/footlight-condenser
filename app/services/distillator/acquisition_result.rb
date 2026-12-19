# frozen_string_literal: true

require "json"
require "digest"
require "time"

module Distillator
  # Provider-neutral, untrusted acquisition evidence. This value object has no
  # authority to alter saved Events, complete a cycle, or publish a graph.
  class AcquisitionResult
    Invalid = Class.new(ArgumentError)
    PROVIDERS = %w[native github_actions].freeze
    STATUSES = %w[completed completed_with_issues failed].freeze
    FORMATS = %w[turtle jsonld json].freeze

    def initialize(document, refresh_cycle_id:, provider:, execution_id:)
      @data = JSON.parse(JSON.generate(document))
      check(@data.is_a?(Hash), "Expected an object")
      check(@data["schema_version"] == 1, "Unsupported schema version")
      check(refresh_cycle_id.is_a?(Integer) && refresh_cycle_id.positive? &&
        @data["refresh_cycle_id"] == refresh_cycle_id, "Cycle identity mismatch")
      check(PROVIDERS.include?(provider) && @data["provider"] == provider, "Provider mismatch")
      check(execution_id.is_a?(String) && !execution_id.strip.empty? &&
        @data["execution_id"] == execution_id, "Execution identity mismatch")
      check(STATUSES.include?(@data["status"]), "Unknown execution status")
      validate_times
      validate_inventory
      validate_payload
    rescue JSON::ParserError, JSON::GeneratorError, TypeError => error
      raise Invalid, error.class.name
    end

    # A matching checksum establishes byte identity, not RDF validity,
    # publisher completeness, authentication or publication authorization.
    def verify_payload!(bytes)
      check(@data["payload"].is_a?(Hash), "No payload declared")
      check(bytes.is_a?(String), "Expected payload bytes")
      check(bytes.bytesize == @data["payload"]["byte_size"], "Payload size mismatch")
      check(Digest::SHA256.hexdigest(bytes) == @data["payload"]["sha256"], "Payload checksum mismatch")
      if @data["payload"]["format"] == "json"
        records = JSON.parse(bytes)
        check(records.is_a?(Array) && records.size == @data["inventory"]["received"], "JSON source inventory mismatch")
      end
      true
    rescue JSON::ParserError
      raise Invalid, "Invalid JSON source inventory"
    end

    def evidence
      JSON.parse(JSON.generate(@data)).slice("schema_version", "refresh_cycle_id", "provider",
        "execution_id", "status", "started_at", "finished_at", "inventory", "payload").merge(
          "inventory_verification" => "unverified",
          "payload_verification" => "unverified",
          "validation" => { "status" => "unverified" })
    end

    private

    def check(condition, message)
      raise Invalid, message unless condition
    end

    def validate_times
      times = %w[started_at finished_at].map do |key|
        value = @data[key]
        check(value.is_a?(String) && value.match?(/(?:Z|[+-]\d\d:\d\d)\z/), "Missing timestamp offset")
        Time.iso8601(value)
      end
      check(times.last >= times.first, "Invalid execution chronology")
    rescue ArgumentError
      raise Invalid, "Invalid execution timestamps"
    end

    def validate_inventory
      inv = @data["inventory"]
      check(inv.is_a?(Hash), "Missing inventory")
      check([true, false, nil].include?(inv["complete"]) && inv.key?("complete"), "Invalid completeness claim")
      counts = %w[received converted excluded unresolved].map { |key| inv[key] }
      check(counts.all? { |n| n.is_a?(Integer) && n >= 0 }, "Invalid inventory counts")
      received, converted, excluded, unresolved = counts
      check(received == converted + excluded + unresolved, "Unaccounted inventory")
      check(inv["complete"] != true || unresolved.zero?, "Unresolved records in complete inventory")
      check(@data["status"] != "completed" || (excluded.zero? && unresolved.zero?), "Unreported issues")
    end

    def validate_payload
      payload = @data["payload"]
      if payload.nil?
        check(@data["status"] == "failed", "Missing payload")
        check(@data["inventory"]["converted"].zero?, "Converted records without payload")
        return
      end
      check(payload.is_a?(Hash), "Invalid payload")
      check(FORMATS.include?(payload["format"]), "Unsupported payload format")
      if payload["format"] == "json"
        inv = @data["inventory"]
        check(inv["converted"] == inv["received"] && inv["excluded"].zero? && inv["unresolved"].zero?,
          "JSON snapshot must retain every received record")
      end
      file = payload["file"]
      check(file.is_a?(String) && file.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/) &&
        !file.include?(".."), "Invalid payload filename")
      check(payload["sha256"].is_a?(String) && payload["sha256"].match?(/\A[0-9a-f]{64}\z/), "Invalid checksum")
      check(payload["byte_size"].is_a?(Integer) && payload["byte_size"] >= 0, "Invalid byte size")
    end
  end
end
