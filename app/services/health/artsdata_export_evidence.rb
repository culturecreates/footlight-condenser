# frozen_string_literal: true

require "time"

module Health
  # Read-only projection of existing Artsdata webhook Messages into one export
  # attempt. DataID creation is the boundary: do not attach old SHACL failures
  # to a newer dataset, or confuse a successful import with SHACL conformance.
  class ArtsdataExportEvidence
    MAX_MESSAGES = 200

    def self.call(website:, assessment: nil)
      new(website, assessment).call
    end

    def initialize(website, assessment)
      @website = website
      @assessment = assessment
    end

    def call
      return { status: "unverified", reason: "Delivery evidence is not applicable to this QA copy or missing artifact.", stages: {} } if @website.test_copy_of_website_id.present? || @website.seedurl.blank?

      publication = Distillator::Publication.latest_for_websites([@website]).fetch(@website.id, nil)
      scope = Message.where(artifact: @website.seedurl, publication_id: publication&.id)
      marker = scope.where("message LIKE ?", "DataID created:%").order(id: :desc).first
      if !publication && !marker
        return { status: "unverified", reason: "No recorded Artsdata dataset registration for this website.", stages: {} }
      end

      # A version-scoped callback can arrive before its registration marker;
      # never merge callbacks from competing versions, and keep legacy
      # chronological intervals explicitly unverified.
      messages = (publication ? scope : scope.where("id >= ?", marker.id)).order(id: :asc).limit(MAX_MESSAGES + 1).to_a
      truncated = messages.size > MAX_MESSAGES
      messages = messages.first(MAX_MESSAGES)
      stages = %i[shacl import post_import].index_with { { status: "unverified" } }

      messages.each do |entry|
        evidence = ArtsdataMessage.classify(entry.message)
        status = evidence[:outcome]
        receipt = { status: status, message_id: entry.id, at: entry.created_at }
        case evidence[:stage]
        when "shacl_callback"
          nodes = evidence[:nodes]
          stages[:shacl] = receipt.merge(violations: evidence[:violations], shapes: evidence[:shapes],
            nodes: nodes.first(30), node_count: nodes.size)
        when "import_callback"
          # Keep the existing assessment danger state for non-accepted imports;
          # the callback itself does not prove rejection vs unknown execution.
          stages[:import] = receipt.merge(status: status == "passed" ? "passed" : "failed", callback_outcome: status, http_code: evidence[:http_code])
        when "post_import_callback"
          stages[:post_import] = receipt
        end
      end

      status = if publication&.failure_stage.present? || %i[import post_import].any? { |key| stages[key][:status] == "failed" }
        "danger"
      elsif stages[:shacl][:status] == "failed"
        "caution"
      elsif stages.values.all? { |stage| stage[:status] == "passed" } && !truncated
        "good"
      else
        "unverified"
      end

      inventory_time = inventory_observed_at
      latest_stage_time = stages.values.filter_map { |stage| stage[:at] }.max || marker&.created_at || publication&.created_at
      evidence_relation = if inventory_time && latest_stage_time < inventory_time
        "predates_inventory"
      else
        "unverified_lineage"
      end

      { status: status, data_id: marker&.message.to_s.sub(/\ADataID created:\s*/, "").strip.presence,
        publication: publication&.evidence, dataset_lineage: publication ? "publication_scoped_callbacks" : "unverified",
        registered_at: marker&.created_at || publication&.registration_confirmed_at, last_stage_at: latest_stage_time,
        inventory_observed_at: inventory_time, evidence_relation: evidence_relation,
        registration_message_id: marker&.id, truncated: truncated, stages: stages }
    end

    private

    def inventory_observed_at
      # Only compare against an independently verified configured capture.
      return unless @assessment&.dig(:confidence, :independent_inventory)
      raw = @assessment.dig(:confidence, :inventory_evidence, :observed_at)
      raw ||= @assessment.dig(:dimensions, "coverage", :metrics, :inventory_observed_at)
      return if raw.blank?
      raw.is_a?(Time) ? raw : Time.iso8601(raw.to_s)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
