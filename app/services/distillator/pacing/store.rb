module Distillator
  module Pacing
    class Store
      # Independent sessions are essential: a DSL/preprocessing transaction
      # must not hide reservations or roll back feedback from an actual fetch.
      class Connection < ActiveRecord::Base
        self.abstract_class = true
      end
      MUTEX = Mutex.new

      def self.pool
        MUTEX.synchronize do
          @pool ||= Connection.establish_connection(ActiveRecord::Base.connection_db_config.configuration_hash.merge(
            pool: ENV.fetch("DISTILLATOR_PACING_DB_POOL", 5).to_i.clamp(1, 100), checkout_timeout: 0))
        end
      end

      def self.checkout
        pool.checkout(0)
      rescue ActiveRecord::ConnectionTimeoutError
        raise Deferred.new(reason: "pacing_controller_busy", retry_at: Time.current + 5.seconds)
      end

      def self.now(connection) = connection.select_value("SELECT clock_timestamp()").to_time

      def self.with_connection
        connection = checkout
        yield connection
      ensure
        pool.checkin(connection) if connection
      end

      def self.update(connection, table, id, values)
        assignments = values.map { |key, value| "#{connection.quote_column_name(key)} = #{connection.quote(value)}" }
        connection.update("UPDATE #{table} SET #{assignments.join(', ')} WHERE id = #{Integer(id)}")
      end
    end
  end
end
