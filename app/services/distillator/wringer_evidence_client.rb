# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "time"
require "uri"

module Distillator
  # Transitional Wringer HTTP evidence fallback. The existing /websites/wring
  # endpoint returns a cached page, or fetches it when absent/expired.
  # Only the parent acquires HTML; saved-document DSL still runs in the
  # network-denied subprocess. Distillator cache entries are never modified.
  class WringerEvidenceClient
    Unavailable = Class.new(StandardError)
    MAX_RESPONSE_BYTES = 8 * 1024 * 1024

    def initialize(base_url: WringerEndpoint.current.legacy_lookup_base_url)
      @base = URI.parse(base_url.to_s)
    rescue URI::InvalidURIError
      @base = nil
    end

    def enabled?
      @base.is_a?(URI::HTTP) && @base.host.present? && @base.query.nil? && @base.fragment.nil?
    end

    def lookup(keys:, max_age_days: 21)
      return unless enabled?
      raise Unavailable, "Invalid historical evidence age" unless max_age_days.is_a?(Integer) && max_age_days.between?(1, 36_500)
      raise Unavailable, "No supported Wringer lookup keys" if keys.empty?

      # Wringer's existing key normalization decodes the supplied URL once.
      # The response identifies the actual key; require an exact match with
      # either the native or the legacy key (e.g. the encoded ligature case).
      url = keys.first.normalized_url
      payload = request_document(url, max_age_days: max_age_days)
      return unless payload

      # Wringer's force_scrape_every_hrs checks the latest ATTEMPT, not the
      # last success. A recent failed attempt can hide stale last-good HTML.
      if payload.key?("successful_refresh") && stale_success?(payload, max_age_days) && !payload["fetched"]
        payload = request_document(url, max_age_days: max_age_days, force: true)
        return unless payload
      end

      key = keys.find { |candidate| candidate.uri_key == payload["uri"] }
      raise Unavailable, "Wringer returned a mismatched saved-document key" unless key
      raise Unavailable, "Wringer lacks persisted evidence metadata" unless
        payload["id"].is_a?(Integer) && payload["uri"].is_a?(String) &&
        payload.key?("scrape_date") && payload.key?("successful_refresh") &&
        payload.key?("http_code") && payload.key?("html")

      row = { "id" => payload["id"], "uri" => payload["uri"], "html" => payload["html"],
        "successful_refresh" => payload["successful_refresh"], "scrape_date" => payload["scrape_date"],
        "http_response_code" => payload["http_code"], "final_url" => payload["final_url"] }
      origin = "#{@base.scheme}://#{@base.host}:#{@base.port}#{@base.path}"
      { row: row, key: key, provenance: {
        provider_endpoint_fingerprint: Digest::SHA256.hexdigest(origin),
        fetched_by_wringer: payload["fetched"] == true,
        service: "wringer_http", read_only: false
      } }
    rescue JSON::ParserError, Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError,
        Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Net::ProtocolError => error
      raise Unavailable, "Wringer evidence HTTP request failed (#{error.class})"
    end

    private

    def stale_success?(payload, max_age_days)
      observed = payload["successful_refresh"]
      return true if observed.blank? # No authenticated success time: retry once.
      Time.iso8601(observed) < Time.current - max_age_days.days
    rescue ArgumentError, TypeError
      true
    end

    def request_document(url, max_age_days:, force: false)
      uri = @base.dup
      uri.path = "#{uri.path.delete_suffix("/")}/websites/wring.json"
      params = { "uri" => url, "force_scrape_every_hrs" => (max_age_days * 24).to_s }
      params["force_scrape"] = "true" if force
      uri.query = URI.encode_www_form(params)
      request = Net::HTTP::Get.new(uri)
      request.basic_auth(URI::DEFAULT_PARSER.unescape(@base.user),
        URI::DEFAULT_PARSER.unescape(@base.password.to_s)) if @base.user
      response = Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https",
        open_timeout: 3, read_timeout: 15, write_timeout: 3, max_retries: 0) { |http| http.request(request) }
      return if response.code == "204"
      raise Unavailable, "Wringer evidence endpoint returned HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
      body = response.body.to_s
      raise Unavailable, "Wringer evidence response exceeds #{MAX_RESPONSE_BYTES} bytes" if body.bytesize > MAX_RESPONSE_BYTES
      parsed = JSON.parse(body)
      raise Unavailable, "Wringer evidence response is not a JSON object" unless parsed.is_a?(Hash)
      parsed
    end
  end
end
