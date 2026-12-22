# frozen_string_literal: true

module Distillator
  # Summarize the existing operational error list without logging extracted
  # values, DSL instructions, exception payloads or arbitrary error text.
  # The Property ID is reported by the failing execution, not guessed from
  # current Statement status (which may still describe a last-good value).
  module RefreshFailureMessage
    MAX_LENGTH = 500
    REASONS = {
      "Virtual collection acquisition or generation could not be verified" => "Virtual collection acquisition or generation could not be verified",
      "Virtual collection inventory could not be verified" => "Virtual collection inventory could not be verified",
      "Virtual Event requires a current generation pin" => "Virtual Event requires a current generation pin",
      "DSL returned blank result (possible parsing failure)" => "DSL returned blank result (possible parsing failure)",
      "DSL returned blank result without verified acquisition or explicit empty literal" => "Blank result without verified acquisition",
      "DSL returned blank formatted result (last-good value retained)" => "Blank formatted result; last-good retained",
      "Exactly one non-manual selected ResourceList URL Source is required" => "Missing or ambiguous selected URL Source dependency",
      "ResourceList URL Source did not produce a valid, unique URL array" => "URL dependency did not produce a valid, unique URL array",
      "Coordinated ResourceList refresh is still in progress" => "Coordinated discovery still in progress",
      "POST-based DSL is not eligible for read-only verification" => "POST-based DSL not eligible for read-only verification",
      "Manual or empty Dates sources cannot be independently extracted" => "Manual or empty dependency cannot be independently extracted"
    }.freeze
    ABORT_TYPES = %w[LinkedDataLookupError FetchUnsupported MissingComparisonHtml RefreshError].freeze

    def self.call(webpage:, errors:)
      groups = Hash.new { |h, key| h[key] = [] }
      Array(errors).each do |entry|
        unless entry.is_a?(Hash)
          groups[nil] << classify(entry)
          next
        end
        entry.each do |key, value|
          match = /\AProperty id ([1-9]\d*)\z/.match(key.to_s)
          id = match && match[1].to_i
          groups[id].concat(Array(value).flatten.map { |item| classify(item) })
          groups[id] << "Unclassified extraction error" if groups[id].empty?
        end
      end
      labels = Property.where(id: groups.keys.compact).pluck(:id, :label).to_h
      prefix = "#{webpage.rdfs_class.name} webpage #{webpage.id}: "
      parts = groups.sort_by { |id, _| [id.nil? ? 1 : 0, id.to_i] }.map do |id, reasons|
        label = labels[id].to_s.squish.first(60).presence
        property = id ? ["Property id #{id}", label].compact.join(" — ") : "Unknown Property"
        "#{property}: #{reasons.uniq.join('; ')}"
      end
      parts = ["Extraction failed; Property and reason unavailable"] if parts.empty?
      # Always reserve room to acknowledge omitted groups instead of silently
      # implying that the first few Properties were the only failures.
      kept = []
      parts.each do |part|
        break if (prefix + (kept + [part]).join(" | ")).length > MAX_LENGTH - 45
        kept << part
      end
      if kept.empty?
        kept << parts.first.first(MAX_LENGTH - prefix.length - 45)
      end
      omitted = parts.size - kept.size
      message = prefix + kept.join(" | ")
      message += " | +#{omitted} more Property groups; inspect Statements" if omitted.positive?
      message.first(MAX_LENGTH)
    end

    def self.classify(value)
      return "Unclassified extraction error" unless value.is_a?(String)

      return REASONS.fetch(value) if REASONS.key?(value)
      if (match = /\AScrape aborted \(([A-Za-z0-9_:]+)\)/.match(value))
        type = match[1]
        return ABORT_TYPES.include?(type) ? "DSL aborted (#{type})" : "DSL aborted; inspect Statement"
      end
      "Unclassified extraction error"
    end
    private_class_method :classify
  end
end
