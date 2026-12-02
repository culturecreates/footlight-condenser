# frozen_string_literal: true

module ResourceLists
  # Shared output validation for legacy configured-page diagnostics and the
  # bounded collector. Never transforms URL bytes or invents RDF identities.
  module DiscoveryValues
    def self.normalize(value, label:, website:, allow_empty: false, allow_duplicates: false)
      if value.is_a?(Array) && value.first == "abort_update"
        raise ArgumentError, "DSL aborted: #{value[1].inspect.first(300)}"
      end
      values = value.is_a?(Array) ? value : [value]
      raise ArgumentError, "Empty extraction — [] is not a successful test" if values.empty? && !allow_empty
      raise ArgumentError, "Output exceeds #{GroupTest::MAX_ITEMS} values" if values.size > GroupTest::MAX_ITEMS
      unless values.all? { |item| item.is_a?(String) && (label == "Pairing Key List" || item.present?) && item.bytesize <= GroupTest::MAX_VALUE_BYTES }
        raise ArgumentError, "Output contains blank, non-string, or oversized values"
      end

      case label
      when "Webpage URL List"
        values.each do |value|
          uri = URI.parse(value)
          raise ArgumentError, "Invalid HTTP(S) event URL: #{value.first(120)}" unless
            %w[http https].include?(uri.scheme) && uri.host.present? && uri.userinfo.nil?
        end
        raise ArgumentError, "Duplicate event URLs in list" unless allow_duplicates || values.uniq.size == values.size
      when "URI List"
        values = ResourceLists::QaCopyUriList.call(website: website, values: values)
        raise ArgumentError, "Duplicate RDF identities in list" unless allow_duplicates || values.uniq.size == values.size
        values.each do |uri|
          expected = "http://kg.footlight.io/resource/#{website.seedurl}_"
          allowed = uri.start_with?(expected)
          allowed ||= website.test_copy_of_website_id.nil? && uri.start_with?("footlight:#{website.seedurl}_")
          raise ArgumentError, "Invalid RDF identity namespace: #{uri.first(100)}" unless allowed
        end
      when "Pairing Key List"
        # Empty entries remain unkeyed, preserving URL alignment.
        values = values.map(&:strip)
      when "RDF Class"
        raise ArgumentError, "Expected one RDF Class value" unless values.one?
      end
      values
    rescue URI::InvalidURIError => error
      raise ArgumentError, "Invalid event URL: #{error.message}"
    end
  end
end
