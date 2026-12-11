# frozen_string_literal: true

require "securerandom"
require "fileutils"
require "json"

module SourceTests
  # Small, bounded local workspace store, independent of Rails' disabled
  # development cache and operational fetch-cache rows. Tokens are scoped to
  # the saved Source and webpage. Expiry/eviction is explicit, never a refetch.
  class DocumentSnapshots
    Unavailable = Class.new(StandardError)
    TTL = 30.minutes
    MAX_ENTRIES = 32
    MAX_FILE_BYTES = 4_100_000

    def self.store(observation, source:, webpage:)
      document = observation.document
      payload = {
        source_id: source.id, webpage_id: webpage.id, website_id: webpage.website_id, url: webpage.url,
        created_at: Time.current.iso8601, mode: observation.mode,
        document: { id: document.id, body: document.content,
          successful_refresh: document.successful_refresh.iso8601, scrape_date: document.scrape_date&.iso8601,
          http_response_code: document.http_response_code, final_url: document.final_url,
          uri_key: document.uri_key, provenance: document.provenance }
      }
      json = JSON.generate(payload)
      raise Unavailable, "Diagnostic snapshot exceeds its storage limit" if json.bytesize > MAX_FILE_BYTES

      with_lock do |directory|
        paths = prune(directory)
        paths.sort_by { |path| File.mtime(path) }.take([paths.size - MAX_ENTRIES + 1, 0].max).each { |path| File.delete(path) }
        token = SecureRandom.hex(24)
        File.open(directory.join("#{token}.json"), File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.write(json) }
        token
      end
    end

    def self.load(token, source:, webpage:)
      raise Unavailable, "Invalid diagnostic snapshot token" unless token.to_s.match?(/\A[0-9a-f]{48}\z/)
      with_lock do |directory|
        path = directory.join("#{token}.json")
        prune(directory)
        raise Unavailable, "Diagnostic snapshot expired or was evicted; choose a new test" unless path.file?
        raise Unavailable, "Diagnostic snapshot exceeds its storage limit" if path.size > MAX_FILE_BYTES
        payload = JSON.parse(path.read)
        unless payload.values_at("source_id", "webpage_id", "website_id", "url") == [source.id, webpage.id, webpage.website_id, webpage.url]
          raise Unavailable, "Diagnostic snapshot belongs to another Source or webpage"
        end
        data = payload.fetch("document").symbolize_keys
        data[:successful_refresh] = Time.iso8601(data.fetch(:successful_refresh))
        data[:scrape_date] = Time.iso8601(data[:scrape_date]) if data[:scrape_date]
        data[:provenance] = data.fetch(:provenance).symbolize_keys
        document = Distillator::CachedDocumentResolver::Document.new(**data, html: nil)
        DocumentProvider.validate!(document)
        DocumentProvider::Observation.new(document: document, mode: payload.fetch("mode"))
      end
    rescue JSON::ParserError, KeyError, ArgumentError => error
      raise Unavailable, "Invalid diagnostic snapshot (#{error.class})"
    end

    def self.with_lock
      directory = self.directory
      FileUtils.mkdir_p(directory, mode: 0o700)
      File.open(directory.join(".lock"), File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield directory
      end
    rescue SystemCallError => error
      raise Unavailable, "Diagnostic snapshot storage unavailable (#{error.class})"
    end
    private_class_method :with_lock

    def self.directory
      Rails.root.join("tmp", "source_test_documents")
    end
    private_class_method :directory

    def self.prune(directory)
      paths = Dir.glob(directory.join("*.json").to_s)
      cutoff = Time.current - TTL
      paths.reject do |path|
        expired = File.mtime(path) < cutoff
        File.delete(path) if expired
        expired
      end
    end
    private_class_method :prune
  end
end
