# frozen_string_literal: true
require "cgi"
require "nokogiri"
require "uri"

module BilingualAcceptance
  class Cache
    attr_reader :rows
    def initialize(rows:, fallback_rows: [])
      @rows = rows
      @by_key = rows.group_by { |row| row.fetch("uri") }
      @fallback_by_key = fallback_rows.group_by { |row| row.fetch("uri") }
      @metadata = {}
      # Only a publisher-declared own-language URL may alias an exact cache
      # record. Never invent www aliases or translated slugs.
      @declared_self = (rows + fallback_rows).each_with_object(Hash.new { |h, k| h[k] = [] }) do |row, aliases|
        next if row["html"].blank?
        doc = Nokogiri::HTML(row["html"])
        language = doc.at_css("html")&.[]("lang").to_s.split(/[-_]/).first
        next unless %w[en fr].include?(language)
        source_url = Addressable::URI.parse(decoded_url(row)).normalize
        doc.css('head link[rel~="alternate"][hreflang][href]').each do |link|
          next unless link["hreflang"].to_s.split(/[-_]/).first == language
          target = Addressable::URI.join(source_url.to_s, link["href"]).normalize
          next unless target.scheme == source_url.scheme && target.host.to_s.sub(/\Awww\./, "") == source_url.host.to_s.sub(/\Awww\./, "") &&
            target.path == source_url.path && target.query == source_url.query
          aliases[target.to_s] << row
        end
      rescue Addressable::URI::InvalidURIError
        next
      end
    end
    def lookup(url)
      keys = [url, Distillator::WringerUrlKey.call(url).uri_key, Distillator::WringerUrlKey.legacy(url).uri_key].uniq
      found = resolve(keys, url)
      return { "status" => "INCONCLUSIVE", "classification" => "no_cache_row", "url" => url } if found.empty?
      return { "status" => "INCONCLUSIVE", "classification" => "ambiguous_cache_key", "url" => url } unless found.one?
      result = metadata(found.first).merge("url" => url)
      if found.first["cache_origin"] == "condenser_snapshot"
        result["primary_wringer_evidence"] = keys.flat_map { |key| @by_key.fetch(key, []) }.uniq.map do |row|
          { "latest_http_status" => row["http_response_code"].to_i, "html_present" => row["html"].present?, "successful_refresh" => row["successful_refresh"] }
        end
      end
      result
    rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
      { "status" => "INCONCLUSIVE", "classification" => "unsupported_url", "url" => url }
    end
    def row_for(url)
      keys = [url, Distillator::WringerUrlKey.call(url).uri_key, Distillator::WringerUrlKey.legacy(url).uri_key].uniq
      found = resolve(keys, url)
      found.one? ? found.first : nil
    end
    def metadata(row)
      metadata_key = [row.fetch("cache_origin", "wringer_csv"), row.fetch("uri")]
      @metadata[metadata_key] ||= begin
        body = row["html"]
        if body.to_s.empty?
          { "status" => "INCONCLUSIVE", "classification" => "empty_html", "latest_http_status" => row["http_response_code"].to_i,
            "scrape_date" => row["scrape_date"], "successful_refresh" => row["successful_refresh"] }
        else
          if body.lstrip.start_with?("<?xml") || body.match?(/\A\s*<(?:urlset|sitemapindex)\b/)
            xml = Nokogiri::XML(body) { |config| config.strict.nonet }
            if %w[urlset sitemapindex].include?(xml.root&.name)
              next_value = { "status" => "PASS", "classification" => "historical_resource_list_xml",
                "latest_http_status" => row["http_response_code"].to_i, "html_sha256" => Digest::SHA256.hexdigest(body),
                "html_bytes" => body.bytesize, "xml_root" => xml.root.name, "alternates" => [] }
              @metadata[metadata_key] = next_value
              return next_value
            end
          end
          success_marker = row["successful_refresh"].presence unless row["successful_refresh"].to_s.downcase.in?(%w[f false 0])
          audit = ResourceLists::OfflineCachedPageAudit.call(body: body, http_code: row["http_response_code"], successful_refresh: success_marker)
          doc = Nokogiri::HTML(body)
          past_marker = doc.at_xpath("//*[contains(concat(' ', normalize-space(@class), ' '), ' info__wrapper ')]/*[@data-tag='evenement_passe' or @data-tag='past_event']")
          language = doc.at_xpath("/html/@lang")&.value.to_s.downcase.split(/[-_]/).first
          alternates = doc.xpath("//link[@hreflang and @href]").filter_map do |link|
            target = link["hreflang"].downcase.split(/[-_]/).first
            next unless %w[fr en].include?(target)
            url = Addressable::URI.join(decoded_url(row), link["href"]).normalize.to_s
            next unless URI(url).is_a?(URI::HTTP)
            { "language" => target, "url" => url, "basis" => "declared_hreflang" }
          rescue URI::InvalidURIError
            nil
          end.uniq
          retained = row["http_response_code"].to_i == 404 && success_marker.present?
          usable = audit.status == "candidate" || (audit.status == "review" && audit.reasons == ["last_attempt_failed_last_good_retained"])
          { "status" => usable ? "PASS" : "INCONCLUSIVE", "classification" => usable ? (retained ? "retained_last_good_after_404" : "usable_historical") : "suspicious_or_unsupported_html",
            "declared_language" => language, "latest_http_status" => row["http_response_code"].to_i,
            "scrape_date" => row["scrape_date"], "successful_refresh" => row["successful_refresh"],
            "html_sha256" => Digest::SHA256.hexdigest(body), "html_bytes" => body.bytesize,
            "positive_past_marker" => past_marker&.[]("data-tag"),
            "quality_reasons" => audit.reasons, "alternates" => alternates }
            .merge("cache_origin" => row.fetch("cache_origin", "wringer_csv"))
        end
      end
    rescue Nokogiri::XML::SyntaxError
      { "status" => "INCONCLUSIVE", "classification" => "malformed_xml" }
    end
    def inventory
      rows.group_by { |row| decoded_url(row).include?("placedesarts") ? "placedesarts-com" : "amphitheatrecogeco-com" }.transform_values do |values|
        checks = values.map { |row| metadata(row) }
        { "rows" => values.size, "html_present" => values.count { |row| row["html"].to_s.size.positive? },
          "latest_statuses" => values.map { |row| row["http_response_code"].to_s }.tally.sort.to_h,
          "classifications" => checks.map { |item| item.fetch("classification") }.tally.sort.to_h,
          "declared_languages" => checks.map { |item| item["declared_language"].presence || "unknown" }.tally.sort.to_h }
          .merge("positive_past_markers" => checks.filter_map { |item| item["positive_past_marker"] }.tally.sort.to_h)
      end
    end
    def account(graph)
      graph.roots.map do |root|
        original_urls = graph.urls(root)
        initial = original_urls.map { |url| lookup(url) }
        translations = initial.flat_map { |entry| entry.fetch("alternates", []) }.select { |entry| entry["language"] == "en" }
        en = translations.map { |entry| lookup(entry.fetch("url")).merge("identity_basis" => entry.fetch("basis")) }.uniq
        language_checks = { "fr" => initial, "en" => en }
        { "identity" => root.fetch("@id"), "rdf_types" => root.fetch("@type"),
          "population_reconciliation" => { "status" => "INCONCLUSIVE", "reason" => "condenser_snapshot_unavailable" },
          "languages" => language_checks.to_h { |lang, entries| [lang, language_coverage(lang, entries)] },
          "independent_fingerprint" => { "status" => "INCONCLUSIVE", "reason" => "snapshot_sources_and_independent_extraction_required" },
          "published_properties" => root.keys.grep(/\Ahttp/).sort }
      end
    end
    private
    def resolve(keys, url)
      primary = keys.flat_map { |key| @by_key.fetch(key, []) }.uniq
      return primary if primary.any? { |row| row["html"].present? }
      secondary = keys.flat_map { |key| @fallback_by_key.fetch(key, []) }.uniq
      return secondary if secondary.any? { |row| row["html"].present? }
      aliases = @declared_self.fetch(Addressable::URI.parse(url).normalize.to_s, []).uniq
      aliases.any? ? aliases : primary
    end
    def language_coverage(language, entries)
      known = entries.select { |entry| entry["status"] == "PASS" && entry["declared_language"] == language }
      status = known.one? ? "PASS" : "INCONCLUSIVE"
      classification = if entries.empty?
        "no_declared_url"
      elsif known.one?
        known.first["classification"]
      elsif known.size > 1
        "ambiguous_documents"
      elsif entries.one? && entries.first["status"] == "PASS"
        entries.first["declared_language"].present? ? "wrong_document_language" : "language_not_established"
      elsif entries.one?
        entries.first["classification"]
      else
        "missing_or_unverified_language"
      end
      { "status" => status, "classification" => classification,
        "documents" => entries, "extraction" => { "status" => "NOT RUN", "reason" => "condenser_snapshot_sources_unavailable" } }
    end
    def decoded_url(row)
      value = row.fetch("uri")
      value.match?(/\Ahttps?%3a/i) ? CGI.unescape(value) : value
    end
  end
end
