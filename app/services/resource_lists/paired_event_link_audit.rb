# frozen_string_literal: true

require "nokogiri"
require "uri"
require "addressable/uri"

module ResourceLists
  # Read-only, site-neutral post-pair audit of existing EN/FR URL assignments.
  # Only explicit, reciprocal rel=alternate/hreflang links confirm a match.
  # A candidate with missing/challenged HTML stays unverified; mismatching
  # explicit links are a conflict. No fetching, graph mutation or auto-repair.
  class PairedEventLinkAudit
    MAX_BYTES = 5 * 1024 * 1024
    Result = Struct.new(:status, :urls, :details, :reasons, keyword_init: true)

    def self.call(urls:, html_by_language:)
      new(urls: urls, html_by_language: html_by_language).call
    end

    def self.document(url:, html:, language:)
      new(urls: {}, html_by_language: {}).inspect_document(url: url, html: html, language: language)
    end

    def inspect_document(url:, html:, language:)
      inspect_html(url, html, language).slice(:valid, :alternates, :reasons)
    end

    def initialize(urls:, html_by_language:)
      @urls = urls
      @html_by_language = html_by_language
    end

    def call
      raise ArgumentError, "Expected EN/FR URL and HTML hashes" unless languages(@urls) == %w[en fr] &&
        languages(@html_by_language) == %w[en fr]
      urls = %w[en fr].to_h { |lang| [lang, entry(@urls, lang)] }
      raise ArgumentError, "Expected absolute HTTP(S) URLs" unless urls.values.all? { |url| normalized_url(url) == url }
      details = %w[en fr].to_h do |lang|
        [lang, inspect_html(urls.fetch(lang), entry(@html_by_language, lang), lang)]
      end
      reasons = details.flat_map { |lang, value| value[:reasons].map { |reason| "#{lang}:#{reason}" } }
      conflicts = []
      %w[en fr].each do |lang|
        opposite = lang == "en" ? "fr" : "en"
        detail = details.fetch(lang)
        next unless detail[:valid]
        target = urls.fetch(opposite)
        explicit = detail[:alternates].fetch(opposite, [])
        conflicts << "#{lang}:counterpart_mismatch" if explicit.any? && !explicit.include?(target)
        conflicts << "#{lang}:ambiguous_counterpart_links" if explicit.uniq.size > 1
      end
      reasons.concat(conflicts)
      status = if conflicts.any?
        "conflict"
      elsif details.values.all? { |detail| detail[:valid] } &&
          %w[en fr].all? do |lang|
            opposite = lang == "en" ? "fr" : "en"
            details.fetch(lang)[:alternates].fetch(opposite, []) == [urls.fetch(opposite)]
          end
        "verified_reciprocal_links"
      else
        "unverified"
      end
      Result.new(status: status, urls: urls, details: details, reasons: reasons)
    end

    private

    def languages(hash)
      hash.is_a?(Hash) ? hash.keys.map(&:to_s).sort : []
    end

    def entry(hash, key)
      hash.key?(key) ? hash.fetch(key) : hash.fetch(key.to_sym)
    end

    def normalized_url(value, base = nil)
      return nil unless value.is_a?(String) && !value.empty?
      # Publisher hreflang attributes may contain an IRI (for example œ).
      # Percent-encode that declared URL; never infer a translated slug.
      encoded = base ? Addressable::URI.join(base, value).normalize.to_s : Addressable::URI.parse(value).normalize.to_s
      uri = URI.parse(encoded)
      return nil unless %w[http https].include?(uri.scheme) && uri.host && uri.userinfo.nil? &&
        uri.fragment.nil?
      uri.normalize.to_s
    rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
      nil
    end

    def inspect_html(url, html, lang)
      return { valid: false, alternates: {}, reasons: ["missing_or_oversized_html"] } unless
        html.is_a?(String) && html.bytesize.between?(1, MAX_BYTES)
      page_evidence = Distillator::PageEvidence.call(body: html)
      doc = Nokogiri::HTML(html)
      reasons = []
      reasons << "untrusted_page_content" if page_evidence.flagged?
      title = doc.at_css("head title")&.text.to_s.strip
      reasons << "missing_document_title" if title.empty?
      document_lang = doc.at_css("html")&.[]("lang").to_s.downcase.split("-").first.to_s
      reasons << "wrong_html_language" if !document_lang.empty? && document_lang != lang
      canonical = doc.at_css('head link[rel~="canonical"][href]')
      if canonical
        identity = normalized_url(canonical["href"], url)
        reasons << "canonical_identity_mismatch" if identity != url
      end
      alt = Hash.new { |h, k| h[k] = [] }
      doc.css('head link[rel~="alternate"][hreflang][href]').each do |node|
        language = node["hreflang"].to_s.downcase.split("-").first
        next unless %w[en fr].include?(language)
        link = normalized_url(node["href"], url)
        alt[language] << link if link
      end
      alt = alt.transform_values { |links| links.uniq.sort }
      { valid: reasons.empty?, alternates: alt, title: title, reasons: reasons,
        content_status: page_evidence.status }
    end
  end
end
