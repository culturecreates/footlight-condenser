module Distillator
  # External delivery is separate from internal extraction/JSON-LD generation.
  # The existing endpoints are production resources; no non-production opt-in.
  module PublicationPolicy
    class Denied < ArgumentError
      attr_reader :reason

      def initialize(reason, message)
        @reason = reason
        super(message)
      end
    end

    def self.production_environment?
      Rails.env.production? && !TransitionRuntime.staging?
    end

    def self.authorize_environment_and_site!(website)
      raise Denied.new(:environment, "Artsdata publishing is disabled outside Production") unless production_environment?
      raise Denied.new(:unknown_website, "A known Website is required for Artsdata publishing") unless website
      raise Denied.new(:qa_copy, "Artsdata publishing is disabled for QA website copies") if website.test_copy_of_website_id.present?
      true
    end

    def self.authorize!(website)
      authorize_environment_and_site!(website)
      raise Denied.new(:inactive, "Artsdata publishing requires an active Website or an explicit authorized override") unless website.operational_status == "active"
      true
    end

    # Only an explicitly claimed cycle for this Website and executing job can
    # authorize inactive delivery. A request parameter/flag alone never can.
    def self.authorize_delivery!(website, publication_cycle_id: nil, publication_job_id: nil)
      return authorize!(website) if publication_cycle_id.nil? && publication_job_id.nil?

      authorize_environment_and_site!(website)
      cycle = RefreshCycle.find_by(id: publication_cycle_id, website_id: website.id)
      unless cycle && website.operational_status == "inactive" &&
          cycle.status == "exporting" && cycle.inactive_override? &&
          cycle.publication_authorization["seedurl"] == website.seedurl &&
          publication_job_id.present? && cycle.publication_authorization["claimed_job_id"] == publication_job_id &&
          cycle.publication_authorization["claimed_at"].present?
        raise Denied.new(:override, "Inactive publication requires this operation's claimed authorization")
      end
      true
    end

    def self.override_request_available?(website)
      authorize_environment_and_site!(website)
      website.operational_status == "inactive"
    rescue Denied
      false
    end

    def self.allowed?(website)
      authorize!(website)
    rescue Denied
      false
    end

    # Legacy step-by-step operations are keyed by the actual artifact, not
    # cookies or a separately supplied seedurl. Hold the Website row lock
    # through each external operation to serialize it with activity changes.
    def self.with_artifact(artifact, **authorization)
      raise Denied.new(:environment, "Artsdata publishing is disabled outside Production") unless production_environment?
      website = Website.find_by(seedurl: artifact.to_s)
      raise Denied.new(:unknown_website, "A known Website is required for Artsdata publishing") unless website
      website.with_lock do
        authorize_delivery!(website, **authorization)
        yield website
      end
    end
  end
end
