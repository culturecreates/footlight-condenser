# frozen_string_literal: true

require "fileutils"
require "securerandom"

module Dsl
  module Tracing
    # Local pilot, shared across Puma processes on the same filesystem.
    # No dependency on Rails.cache (disabled by default in development).
    # Session stores only an opaque handle; no request parameter accepts it.
    class RefreshReceiptStore
      Unavailable = Class.new(StandardError)
      TTL = 30.minutes
      MAX_ENTRIES = 32
      MAX_BYTES = 1_600_000

      def self.store(receipt)
        json = JSON.generate(receipt)
        raise Unavailable, "Trace receipt exceeds storage limit" if json.bytesize > MAX_BYTES

        with_lock do |directory|
          paths = prune(directory)
          paths.sort_by { |path| File.mtime(path) }.take([paths.size - MAX_ENTRIES + 1, 0].max).each { |path| File.delete(path) }
          token = SecureRandom.hex(24)
          File.open(directory.join("#{token}.json"), File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.write(json) }
          token
        end
      end

      def self.load(token, statement:)
        raise Unavailable, "Invalid trace receipt handle" unless token.to_s.match?(/\A[0-9a-f]{48}\z/)
        with_lock do |directory|
          prune(directory)
          path = directory.join("#{token}.json")
          raise Unavailable, "Trace receipt expired or was evicted" unless path.file?
          raise Unavailable, "Trace receipt exceeds storage limit" if path.size > MAX_BYTES
          receipt = JSON.parse(path.read)
          unless receipt.values_at("statement_id", "source_id", "webpage_id") == [statement.id, statement.source_id, statement.webpage_id]
            raise Unavailable, "Trace receipt belongs to another Statement or Source"
          end
          receipt
        end
      rescue JSON::ParserError, ArgumentError
        raise Unavailable, "Invalid trace receipt"
      end

      def self.with_lock
        directory = Rails.root.join("tmp", "statement_refresh_receipts", Rails.env)
        FileUtils.mkdir_p(directory, mode: 0o700)
        File.open(directory.join(".lock"), File::RDWR | File::CREAT, 0o600) do |lock|
          lock.flock(File::LOCK_EX)
          yield directory
        end
      rescue SystemCallError => error
        raise Unavailable, "Trace receipt storage unavailable (#{error.class})"
      end
      private_class_method :with_lock

      def self.prune(directory)
        cutoff = Time.current - TTL
        Dir.glob(directory.join("*.json").to_s).reject do |path|
          expired = File.mtime(path) < cutoff
          File.delete(path) if expired
          expired
        end
      end
      private_class_method :prune
    end
  end
end
