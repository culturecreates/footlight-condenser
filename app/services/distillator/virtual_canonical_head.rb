# frozen_string_literal: true

require "uri"
require "addressable/uri"

module Distillator
  # A publisher's HEAD Location is identity evidence, not an Event-body fetch.
  # Do not follow it: blocked HTML pages can still supply a canonical URL.
  # Only this configured origin and a single slug under the configured path
  # are admissible. No guessed slug, GET fallback or independent HTML cache.
  class VirtualCanonicalHead
    Invalid = Class.new(ArgumentError)
    REDIRECTS = [301, 302, 303, 307, 308].freeze

    def self.validate_settings!(source_url:, template:, path_prefix:)
      unless template.is_a?(String) && template.scan("{id}").one? && template.bytesize <= 1000 &&
          path_prefix.is_a?(String) && path_prefix.match?(%r{\A/(?:[a-zA-Z0-9_-]+/)+\z})
        raise Invalid, "Specify a HEAD URL template containing {id} once and a canonical path prefix such as /events/"
      end
      source = http_uri!(source_url)
      request = http_uri!(template.sub("{id}", "record-id"))
      raise Invalid, "HEAD URL must use the collection origin" unless origin(request) == origin(source)
    end

    def self.canonical_url!(collection, value)
      uri = http_uri!(value)
      source = http_uri!(collection.source_url)
      suffix = uri.path.delete_prefix(collection.canonical_path_prefix)
      unless origin(uri) == origin(source) && uri.query.nil? &&
          uri.path.start_with?(collection.canonical_path_prefix) &&
          suffix.match?(%r{\A[a-zA-Z0-9][a-zA-Z0-9._~%-]*/?\z}) &&
          !suffix.match?(/%(?:2e|2f|5c)/i)
        raise Invalid, "HEAD did not identify an Event URL under the configured canonical path"
      end
      uri.to_s
    end

    def self.resolve!(collection, record_id, agent: nil)
      validate_settings!(source_url: collection.source_url, template: collection.canonical_head_template,
        path_prefix: collection.canonical_path_prefix)
      encoded = Addressable::URI.encode_component(record_id.to_s, Addressable::URI::CharacterClasses::UNRESERVED)
      request = http_uri!(collection.canonical_head_template.sub("{id}", encoded))
      raise Invalid, "HEAD URL changed origin" unless origin(request) == origin(http_uri!(collection.source_url))
      raise Invalid, "HEAD URL is not safe to fetch" unless FetchGuard.check_url(request.to_s).allowed?

      agent ||= Mechanize.new
      agent.redirect_ok = false
      agent.open_timeout = 10
      agent.read_timeout = 10
      agent.user_agent_alias = NativeFetch::BROWSER_USER_AGENT_ALIAS
      response = Pacing::Context.with_website(collection.website) do
        Pacing::Transport.with_agent(agent, url: request.to_s) { agent.head(request.to_s) }
      end
      raise Pacing::Context.current.deferral if Pacing::Context.current&.deferral
      code = response.code.to_i
      if REDIRECTS.include?(code)
        location = response["location"]
        raise Invalid, "HEAD redirect has no Location" if location.blank?
        canonical_url!(collection, URI.join(request.to_s, location).to_s)
      elsif code.between?(200, 299)
        canonical_url!(collection, request.to_s)
      else
        raise Invalid, "HEAD returned HTTP #{code}"
      end
    rescue Mechanize::ResponseCodeError => error
      raise Invalid, "HEAD returned HTTP #{error.response_code}"
    rescue Mechanize::Error, SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, URI::Error => error
      raise Invalid, "HEAD resolution failed (#{error.class.name})"
    end

    def self.http_uri!(value)
      uri = URI.parse(value.to_s)
      unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? && uri.fragment.nil?
        raise Invalid, "Expected an absolute HTTP(S) URL without credentials or fragment"
      end
      uri
    rescue URI::InvalidURIError
      raise Invalid, "Invalid identity URL"
    end

    def self.origin(uri)
      [uri.scheme.downcase, uri.host.downcase, uri.port]
    end
    private_class_method :http_uri!, :origin
  end
end
