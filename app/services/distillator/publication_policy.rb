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
      Rails.env.production?
    end

    def self.authorize!(website)
      raise Denied.new(:environment, "Artsdata publishing is disabled outside Production") unless production_environment?
      raise Denied.new(:unknown_website, "A known Website is required for Artsdata publishing") unless website
      raise Denied.new(:qa_copy, "Artsdata publishing is disabled for QA website copies") if website.test_copy_of_website_id.present?
      raise Denied.new(:inactive, "Artsdata publishing requires an active Website or an explicit authorized override") unless website.operational_status == "active"
      true
    end

    def self.allowed?(website)
      authorize!(website)
    rescue Denied
      false
    end

    # Legacy step-by-step operations are keyed by the actual artifact, not
    # cookies or a separately supplied seedurl. Hold the Website row lock
    # through each external operation to serialize it with activity changes.
    def self.with_artifact(artifact)
      raise Denied.new(:environment, "Artsdata publishing is disabled outside Production") unless production_environment?
      website = Website.find_by(seedurl: artifact.to_s)
      raise Denied.new(:unknown_website, "A known Website is required for Artsdata publishing") unless website
      website.with_lock do
        authorize!(website)
        yield website
      end
    end
  end
end
