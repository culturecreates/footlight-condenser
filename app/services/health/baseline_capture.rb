module Health
  # Explicit saved-evidence operation. Never called by Health GET, scheduled
  # jobs or publisher requests. A baseline may be impaired or partial.
  class BaselineCapture
    class ConfigurationChanged < StandardError; end

    def self.call(website:)
      website.with_lock do
        existing = HealthBaseline.find_by(website_id: website.id)
        next existing if existing

        configuration = ResourceLists::DiscoveryConfiguration.digest(website)
        settings = BaselinePayload.settings(website)
        started = Time.current
        assessment = Assessment.call(website: website, as_of: started)
        payload = BaselinePayload.call(website: website, assessment: assessment, settings: settings)
        unless assessment.fetch(:configuration_digest) == configuration &&
            ResourceLists::DiscoveryConfiguration.digest(website) == configuration &&
            BaselinePayload.settings(website) == settings
          raise ConfigurationChanged, "Website configuration changed during initial Health baseline capture"
        end

        # Assessment interval, not a claim that every publisher observation
        # was made at the same instant. The strict assessment must succeed.
        HealthBaseline.create!(website: website, captured_at: started, completed_at: Time.current,
          configuration_digest: configuration, payload_version: BaselinePayload::VERSION, payload: payload)
      end
    end
  end
end
