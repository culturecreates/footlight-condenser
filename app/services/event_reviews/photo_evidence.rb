# frozen_string_literal: true

require 'base64'

module EventReviews
  # Supplementary saved image evidence, never a browser/publisher fetch. The
  # version descriptor includes missing/failed assets as well as readable ones.
  class PhotoEvidence
    attr_reader :thumbnail, :snapshot

    def initialize(row)
      @snapshot = []
      raw = JSON.parse(row.cache.to_s) rescue row.cache.to_s
      values = raw.is_a?(Array) ? raw.flatten.grep(String) : raw.is_a?(String) ? [raw] : []
      values.first(3).each do |value|
        if inline_raster?(value)
          @snapshot << { 'kind' => 'inline', 'fingerprint' => Digest::SHA256.hexdigest(value) }
          @thumbnail ||= value
          next
        end
        next unless value.match?(%r{\Ahttps?://}i)
        document = Distillator::CachedDocumentResolver.call(website: row.webpage.website, url: value, wringer: nil, local_only: true)
        unless document
          @snapshot << { 'url' => value, 'state' => 'unavailable' }
          next
        end
        @snapshot << { 'url' => value, 'fingerprint' => document.fingerprint, 'http_status' => document.http_response_code,
          'observed_at' => document.successful_refresh&.iso8601(6), 'last_attempt_at' => document.scrape_date&.iso8601(6),
          'provenance' => document.provenance.deep_stringify_keys }
        next unless document.http_response_code.to_i.between?(200, 299) && document.successful_refresh
        data = document.content
        next unless data.is_a?(String) && data.bytesize <= 128_000
        if inline_raster?(data)
          @thumbnail ||= data
          next
        end
        bytes = data.b
        mime = if bytes.start_with?("\x89PNG\r\n\x1a\n".b) then 'png'
        elsif bytes.start_with?("\xff\xd8\xff".b) then 'jpeg'
        elsif bytes.start_with?('GIF87a', 'GIF89a') then 'gif'
        elsif bytes.start_with?('RIFF') && bytes.byteslice(8, 4) == 'WEBP' then 'webp'
        end
        @thumbnail ||= "data:image/#{mime};base64,#{Base64.strict_encode64(bytes)}" if mime
      rescue Distillator::CachedDocumentResolver::Unavailable
        @snapshot << { 'url' => value, 'state' => 'unavailable' }
      end
    end

    private

    def inline_raster?(value)
      value.bytesize < 256_000 && value.match?(%r{\Adata:image/(?:png|jpeg|gif|webp);base64,[A-Za-z0-9+/=\s]+\z}i)
    end
  end
end
