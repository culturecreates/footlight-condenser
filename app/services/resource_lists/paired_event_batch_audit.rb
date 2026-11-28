# frozen_string_literal: true

module ResourceLists
  # Read-only audit of explicit existing pairing proposals, independent of
  # calendar keys. Detects repeated counterpart assignments across proposals
  # before attempting page-level reciprocal-link verification.
  class PairedEventBatchAudit
    Result = Struct.new(:status, :pairs, :errors, keyword_init: true)

    def self.call(pairs:, html_by_url: {})
      raise ArgumentError, "pairs must be an Array" unless pairs.is_a?(Array)
      raise ArgumentError, "html_by_url must be a Hash" unless html_by_url.is_a?(Hash)

      entries = pairs.each_with_index.map do |pair, index|
        raise ArgumentError, "Invalid pairing entry at #{index}" unless pair.is_a?(Hash)
        urls = pair[:urls] || pair["urls"]
        raise ArgumentError, "Invalid bilingual URLs at #{index}" unless urls.is_a?(Hash) &&
          urls.keys.map(&:to_s).sort == %w[en fr]

        en = urls.key?("en") ? urls["en"] : urls[:en]
        fr = urls.key?("fr") ? urls["fr"] : urls[:fr]
        raise ArgumentError, "Blank bilingual URL at #{index}" unless [en, fr].all? { |value| value.is_a?(String) && !value.strip.empty? }
        { index: index, en: en, fr: fr }
      end
      duplicate_by_language = %i[en fr].to_h do |language|
        frequencies = entries.group_by { |item| item.fetch(language) }
        [language, frequencies.select { |_url, matches| matches.size > 1 }.keys]
      end
      report = entries.map do |entry|
        urls = { "en" => entry[:en], "fr" => entry[:fr] }
        collision = duplicate_by_language.any? { |language, values| values.include?(entry.fetch(language)) }
        if collision
          { index: entry[:index], urls: urls, status: "conflict",
            reasons: ["duplicate_counterpart_assignment"] }
        else
          en_html = html_by_url[entry[:en]]
          fr_html = html_by_url[entry[:fr]]
          if en_html.nil? && fr_html.nil?
            { index: entry[:index], urls: urls, status: "not_audited", reasons: ["no_event_html"] }
          else
            begin
              result = PairedEventLinkAudit.call(
                urls: urls, html_by_language: { "en" => en_html, "fr" => fr_html })
              { index: entry[:index], urls: urls, status: result.status, reasons: result.reasons }
            rescue ArgumentError
              # An unsupported URL is not evidence against other, valid rows.
              { index: entry[:index], urls: urls, status: "unverified", reasons: ["invalid_pair_urls"] }
            end
          end
        end
      end
      status = if report.empty?
        "incomplete"
      elsif report.any? { |item| item[:status] == "conflict" }
        "conflict"
      elsif report.any? { |item| item[:status] != "verified_reciprocal_links" }
        "incomplete"
      else
        "verified"
      end
      Result.new(status: status, pairs: report, errors: [])
    end
  end
end
