# frozen_string_literal: true

# Validate the database configuration Rails actually attached to the connection
# pool. Do not require ActiveRecord::Base.configurations.configs_for to contain
# exactly one test entry: Rails can expose multiple named test configurations,
# or load configuration objects through a different initialization path.
module CondenserLocalTest
  module ActiveDatabaseConfig
    module_function

    def validate!(config:, expected:)
      unless config && config.env_name == "test" &&
          config.adapter == "postgresql" && config.database == expected
        actual = if config
          "#{config.env_name}/#{config.name} adapter=#{config.adapter} database=#{config.database}"
        else
          "none"
        end
        raise ArgumentError, "Refusing unexpected active Rails test database configuration: #{actual}; expected test/postgresql #{expected}"
      end

      config
    end
  end
end
