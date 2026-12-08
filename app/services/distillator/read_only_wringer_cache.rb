# frozen_string_literal: true

require "pg"
require "digest"

module Distillator
  # Transitional evidence adapter, deliberately independent of WringerClient.
  # Every lookup runs in a READ ONLY transaction and rolls back/closes. It never
  # invokes /websites/wring or populates either provider's cache.
  class ReadOnlyWringerCache
    Unavailable = Class.new(StandardError)
    PREFIX = "CONDENSER_WRINGER_EVIDENCE_"

    def initialize(environment: ENV, connect: nil, schema: "public", table: "websites")
      @environment, @connect = environment, connect || PG.method(:connect)
      raise ArgumentError, "Invalid evidence table identifier" unless [schema, table].all? { |name| name.match?(/\A[a-z_][a-z0-9_]*\z/) }
      @table = "#{PG::Connection.quote_ident(schema)}.#{PG::Connection.quote_ident(table)}"
    end

    def enabled?
      BooleanParam.parse(@environment["#{PREFIX}ENABLED"])
    end

    def lookup(keys:)
      return unless enabled?
      configuration = connection_options
      provenance = { provider_database: configuration.fetch(:dbname), provider_table: @table,
        provider_endpoint_fingerprint: Digest::SHA256.hexdigest(configuration.values_at(:host, :port, :dbname, :user).join("\0")) }
      with_connection(configuration) do |connection|
        keys.each do |key|
          rows = connection.exec_params("SELECT id, uri, html, http_response_code, scrape_date, successful_refresh FROM #{@table} WHERE uri = $1 LIMIT 2", [key.uri_key])
          raise Unavailable, "Wringer saved cache key is ambiguous" if rows.ntuples > 1
          return { row: rows.first, key: key, provenance: provenance } if rows.ntuples == 1
        end
      end
      nil
    rescue PG::Error => error
      # libpq messages can contain host/user details. Keep diagnostics bounded
      # and never log connection credentials or document contents.
      raise Unavailable, "Read-only Wringer evidence lookup failed (#{error.class})"
    end

    private

    def connection_options
      if %w[PGHOSTADDR PGSERVICE PGSERVICEFILE].any? { |key| @environment[key].present? }
        raise Unavailable, "Inherited PostgreSQL routing is incompatible with the explicit Wringer evidence target"
      end
      database = @environment["#{PREFIX}DATABASE"].to_s
      host = @environment["#{PREFIX}HOST"].to_s
      port = @environment["#{PREFIX}PORT"].to_s
      raise Unavailable, "Configure the explicit read-only Wringer evidence database, host and port" unless
        database.present? && !database.include?("\0") && host.present? && port.match?(/\A\d{1,5}\z/) && port.to_i.between?(1, 65_535)
      { dbname: database, host: host, port: port.to_i, user: @environment["#{PREFIX}USER"].presence,
        password: @environment["#{PREFIX}PASSWORD"].presence, connect_timeout: 3,
        options: "-c default_transaction_read_only=on -c search_path=pg_catalog,public" }.compact
    end

    def with_connection(configuration)
      connection = @connect.call(**configuration)
      connection.exec("BEGIN READ ONLY")
      connection.exec("SET LOCAL statement_timeout = '5s'")
      connection.exec("SET LOCAL lock_timeout = '1s'")
      raise Unavailable, "Wringer evidence connection is not read-only" unless connection.exec("SHOW transaction_read_only").getvalue(0, 0) == "on"
      yield connection
    ensure
      if connection && !connection.finished?
        begin
          connection.exec("ROLLBACK")
        rescue PG::Error
          nil
        ensure
          connection.finish
        end
      end
    end
  end
end
