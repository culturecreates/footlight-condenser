# frozen_string_literal: true

require "net/http"
require "uri"
require "digest"
require "zip"
require "stringio"
require "zlib"

module Distillator
  # Download an immutable, digest-bearing GitHub artifact. Never extract to disk,
  # forward credentials to storage, or accept arbitrary redirect destinations.
  class GithubArtifactCollector
    Error = Class.new(StandardError)
    MAX_BYTES = 32 * 1024 * 1024
    MAX_ENTRIES = 10
    STORAGE_SUFFIXES = %w[.blob.core.windows.net .actions.githubusercontent.com].freeze

    def initialize(repository:, token:)
      unless repository.is_a?(String) && repository.match?(%r{\A[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+\z}) &&
          !repository.split("/").any? { |part| %w[. ..].include?(part) } && token.is_a?(String) && !token.empty?
        raise Error, "Invalid artifact collector configuration"
      end
      @repository, @token = repository, token
    end

    def call(artifact)
      id, size, digest = artifact.values_at(:id, :size_in_bytes, :digest)
      unless id.is_a?(Integer) && id.positive? && size.is_a?(Integer) && size.between?(1, MAX_BYTES) &&
          digest.is_a?(String) && digest.match?(/\Asha256:[0-9a-f]{64}\z/)
        raise Error, "Missing or invalid artifact identity, size or digest"
      end
      uri = URI("https://api.github.com/repos/#{@repository}/actions/artifacts/#{id}/zip")
      location = nil
      download(uri, authenticated: true) do |response|
        raise Error, "Expected GitHub artifact redirect" unless response.code == "302"
        location = response["Location"]
      end
      target = URI.parse(location.to_s)
      unless target.is_a?(URI::HTTPS) && target.port == 443 && target.userinfo.nil? && target.fragment.nil? &&
          STORAGE_SUFFIXES.any? { |suffix| target.host.to_s.downcase.end_with?(suffix) }
        raise Error, "Untrusted artifact storage redirect"
      end
      bytes = +"".b
      download(target, authenticated: false) do |response|
        raise Error, "Artifact download HTTP #{response.code}" unless response.code == "200"
        response.read_body do |chunk|
          raise Error, "Compressed archive exceeds bound" if bytes.bytesize + chunk.bytesize > MAX_BYTES
          bytes << chunk.b
        end
      end
      raise Error, "Archive digest mismatch" unless "sha256:#{Digest::SHA256.hexdigest(bytes)}" == digest
      extract(bytes)
    rescue URI::InvalidURIError, Zip::Error, Zlib::Error, IOError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => error
      raise Error, "Artifact retrieval failed (#{error.class})"
    end

    private

    def download(uri, authenticated:)
      req = Net::HTTP::Get.new(uri)
      req["Accept-Encoding"] = "identity"
      if authenticated
        req["Authorization"] = "Bearer #{@token}"
        req["Accept"] = "application/vnd.github+json"
        req["X-GitHub-Api-Version"] = "2026-03-10"
      end
      # No environment proxy, no redirects or automatic retries.
      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.use_ssl = true
      http.open_timeout = 10
      http.read_timeout = 20
      http.max_retries = 0
      http.start { |connection| connection.request(req) { |response| yield response } }
    end

    def extract(bytes)
      files = {}
      total = 0
      # Streaming entry iteration avoids rubyzip's filename-keyed entry set,
      # which could hide duplicate filenames.
      Zip::InputStream.open(StringIO.new(bytes)) do |stream|
        while (entry = stream.get_next_entry)
          name = entry.name
          unless entry.file? && name.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/) &&
              !name.include?("..") && !files.key?(name) && files.size < MAX_ENTRIES
            raise Error, "Unsafe, duplicate or excessive archive entry"
          end
          content = +"".b
          while (chunk = stream.read(16_384)) && !chunk.empty?
            total += chunk.bytesize
            raise Error, "Uncompressed archive exceeds bound" if total > MAX_BYTES
            content << chunk
          end
          files[name] = content
        end
      end
      raise Error, "Missing result manifest" unless files.key?("result.json")
      files
    end
  end
end
