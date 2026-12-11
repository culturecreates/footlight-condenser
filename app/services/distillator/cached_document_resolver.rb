# frozen_string_literal: true

require "time"
require "digest"

module Distillator
  # Distillator cache wins; an absent key falls back to the configured Wringer
  # HTTP cache-or-fetch endpoint. No local cache entries or Statements are
  # created by an evidence lookup.
  class CachedDocumentResolver
    Unavailable = Class.new(StandardError)
    Key = Data.define(:kind, :uri_key, :normalized_url)
    Document = Data.define(:id, :body, :html, :successful_refresh, :scrape_date,
      :http_response_code, :final_url, :uri_key, :provenance) do
      def content_field
        http_response_code.to_i.between?(200, 299) ? (body.present? ? "body" : "html") : (html.present? ? "html" : "body")
      end

      def content
        content_field == "body" ? body : html
      end

      def fingerprint
        Digest::SHA256.hexdigest(content) if content.is_a?(String)
      end
    end

    def self.call(website:, url:, wringer: WringerEvidenceClient.new, local_only: false)
      keys = []
      [[:normalized, :call], [:legacy, :legacy]].each do |kind, method|
        value = WringerUrlKey.public_send(method, url)
        next if value.normalized_url == "Error: not a URI"
        keys << Key.new(kind: kind.to_s, uri_key: value.uri_key, normalized_url: value.normalized_url)
      rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
        next
      end
      keys = keys.uniq(&:uri_key)
      raise Unavailable, "Saved-document URL has no supported cache key" if keys.empty?
      qa = website.test_copy_of_website_id.present?
      if qa
        keys.each do |key|
          private_key = QaFetchIsolation.cache_key(uri_key: key.uri_key, website_id: website.id)
          row = FetchCache.find_by(uri_key: private_key)
          return from_distillator(row, key: key, stored_key: private_key, namespace: "qa_private", original_url: url) if row
        end
      end
      keys.each do |key|
        row = FetchCache.find_by(uri_key: key.uri_key)
        return from_distillator(row, key: key, stored_key: key.uri_key,
          namespace: qa ? "inherited_read_only" : "shared_read_only", original_url: url) if row
      end
      # An explicit local-only inspection must not invoke cache-or-fetch remotely.
      return if local_only
      return unless wringer.enabled?

      found = wringer.lookup(keys: keys, max_age_days: EventLifecycle::Policy.for(website).configuration.fetch("max_evidence_age_days"))
      return unless found
      row, key = found.fetch(:row), found.fetch(:key)
      Document.new(id: Integer(row.fetch("id")), body: nil, html: row["html"],
        successful_refresh: timestamp(row["successful_refresh"]), scrape_date: timestamp(row["scrape_date"]),
        http_response_code: (Integer(row["http_response_code"]) if row["http_response_code"]), final_url: row["final_url"],
        uri_key: row.fetch("uri"), provenance: found.fetch(:provenance).merge(provider: "wringer",
          namespace: qa ? "inherited_read_only" : "shared_read_only", read_only: false,
          provider_record_id: Integer(row.fetch("id")), provider_uri: row.fetch("uri"), lookup_key_kind: key.kind,
          original_url: url, successful_refresh_raw: row["successful_refresh"], final_url_recorded: row["final_url"].present?))
    rescue ArgumentError, TypeError, KeyError => error
      raise Unavailable, "Saved-document metadata is invalid (#{error.class})"
    end

    def self.from_distillator(row, key:, stored_key:, namespace:, original_url:)
      Document.new(id: row.id, body: row.body, html: row.html, successful_refresh: row.successful_refresh,
        scrape_date: row.scrape_date, http_response_code: row.http_response_code, final_url: row.final_url,
        uri_key: stored_key, provenance: { provider: "distillator", provider_record_id: row.id,
          provider_uri: stored_key, lookup_key_kind: key.kind, namespace: namespace, read_only: true,
          original_url: original_url, normalized_url: key.normalized_url, final_url_recorded: row.final_url.present? })
    end
    private_class_method :from_distillator

    def self.timestamp(value)
      return if value.nil?
      return value.getutc if value.is_a?(Time)
      text = value.to_s
      raise ArgumentError, "Invalid observation timestamp" unless text.match?(/\A\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}/)
      text = text.sub(" ", "T")
      # Rails stores its timestamp-without-time-zone values in UTC. Preserve
      # the original field separately; never use lookup/classification time.
      text += "Z" unless text.match?(/(?:Z|[+-]\d{2}(?::?\d{2})?)\z/)
      Time.iso8601(text)
    end
    private_class_method :timestamp
  end
end
