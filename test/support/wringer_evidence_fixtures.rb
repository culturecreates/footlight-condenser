require "pg"

module WringerEvidenceFixtures
  def wringer_evidence_environment
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    actual = ActiveRecord::Base.connection.raw_connection
    raise "Only the guarded disposable database is permitted" unless config.fetch(:database).end_with?("_test") && actual.db == config.fetch(:database)
    { "CONDENSER_WRINGER_EVIDENCE_ENABLED" => "true", "CONDENSER_WRINGER_EVIDENCE_DATABASE" => actual.db,
      "CONDENSER_WRINGER_EVIDENCE_HOST" => actual.host, "CONDENSER_WRINGER_EVIDENCE_PORT" => actual.port.to_s,
      "CONDENSER_WRINGER_EVIDENCE_USER" => actual.user }
  end

  def wringer_evidence_provider(rows = [])
    environment = wringer_evidence_environment
    connect = ->(**options) do
      raise "Unexpected fixture database" unless options.fetch(:dbname) == environment.fetch("CONDENSER_WRINGER_EVIDENCE_DATABASE")
      connection = PG.connect(**options.except(:options))
      begin
        connection.exec("CREATE TEMP TABLE cached_documents (id integer, uri text, html text, http_response_code integer, scrape_date timestamp, successful_refresh timestamp)")
        rows.each do |uri, values|
          values = { html: values } if values.is_a?(String)
          fields = { id: 1, status: 200, scrape_date: "2026-12-01 12:00:00", successful_refresh: "2026-12-01 12:00:00" }.merge(values)
          connection.exec_params("INSERT INTO cached_documents VALUES ($1, $2, $3, $4, $5, $6)",
            [fields[:id], uri, fields[:html], fields[:status], fields[:scrape_date], fields[:successful_refresh]])
        end
        connection
      rescue Exception
        connection.finish
        raise
      end
    end
    Distillator::ReadOnlyWringerCache.new(environment: environment, connect: connect, schema: "pg_temp", table: "cached_documents")
  end
end
