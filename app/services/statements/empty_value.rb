# frozen_string_literal: true

module Statements
  # Semantic absence, not truthiness: false and zero can be meaningful.
  # Use for optional extraction and export filtering, not as proof of
  # publisher-declared absence. Do not parse arbitrary nonempty values.
  module EmptyValue
    def self.call(value)
      case value
      when NilClass then true
      when String
        stripped = value.strip
        return true if stripped.empty? || stripped == "null"
        if stripped.start_with?("[", "{", '"')
          begin
            parsed = JSON.parse(stripped)
            return call(parsed) unless parsed == value
          rescue JSON::ParserError
            # Literal nonempty string.
          end
        end
        false
      when Array then value.all? { |entry| call(entry) }
      when Hash then value.empty?
      else false
      end
    end
  end
end
