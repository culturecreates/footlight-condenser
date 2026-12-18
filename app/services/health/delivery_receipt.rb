# frozen_string_literal: true

module Health
  # Shared import-result interpretation for saved callbacks. An artifact-level
  # callback does not establish the dataset version or its causal lineage.
  module DeliveryReceipt
    SUCCESS_PATTERN = '^Artsdata import result:[[:space:]]*[{][[:space:]]*:code[[:space:]]*=>[[:space:]]*204([,[:space:]}]|$)'.freeze

    def self.import_passed?(body)
      body.to_s.match?(Regexp.new(SUCCESS_PATTERN, Regexp::IGNORECASE))
    end

    def self.successful_imports(website)
      return Message.none if website.test_copy_of_website_id.present?

      Message.where(artifact: website.seedurl).where("message ILIKE ?", "Artsdata import result:%")
        .where("message ~* ?", SUCCESS_PATTERN)
    end
  end
end
