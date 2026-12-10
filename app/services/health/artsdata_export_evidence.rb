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
      scope = Message.where(artifact: @website.seedurl)
      marker = scope.where("message LIKE ?", "DataID created:%").order(id: :desc).first
      return { status: "unverified", reason: "No recorded Artsdata dataset registration for this website.", stages: {} } unless marker

      messages = scope.where("id >= ?", marker.id).order(id: :asc).limit(MAX_MESSAGES + 1).to_a
      truncated = messages.size > MAX_MESSAGES
      messages = messages.first(MAX_MESSAGES)
      stages = %i[shacl import post_import].index_with { { status: "unverified" } }

      messages.each do |entry|
        body = entry.message.to_s
        case body
        when /\APassed SHACL\b/i
          stages[:shacl] = { status: "passed", message_id: entry.id, at: entry.created_at, violations: 0, shapes: [], nodes: [] }
        when /\AFailed SHACL\b/i
          count = body[/\bwith\s+(\d+)\s+violations?\b/i, 1]
          shapes = body[/\bin shapes:\s*(.*?)\s+for nodes:/i, 1].to_s
          nodes = body.split(/\bfor nodes:\s*/i, 2).last.to_s
            .scan(%r{https?://kg\.footlight\.io/resource/[^\s,]+}).uniq
          stages[:shacl] = { status: "failed", message_id: entry.id, at: entry.created_at,
            violations: count&.to_i, shapes: shapes.scan(%r{https?://kg\.artsdata\.ca/shacl/[^\s,]+}).uniq,
            nodes: nodes.first(30), node_count: nodes.size }
        when /\AArtsdata import result:/i
          stages[:import] = { status: DeliveryReceipt.import_passed?(body) ? "passed" : "failed",
            message_id: entry.id, at: entry.created_at }
        when /\AArtsdata post import SPARQLs result:/i
          failed = body[/Failed SPARQLs:\s*([^"]*)"/i, 1]
          status = if !body.match?(/\bcode=>204\b/) || (failed && failed.strip.present?)
            "failed"
          elsif failed
            "passed"
          else
            "unverified"
          end
          stages[:post_import] = { status: status, message_id: entry.id, at: entry.created_at }
        end
      end

      status = if %i[import post_import].any? { |key| stages[key][:status] == "failed" }
        "danger"
      elsif stages[:shacl][:status] == "failed"
        "caution"
      elsif stages.values.all? { |stage| stage[:status] == "passed" } && !truncated
        "good"
      else
        "unverified"
      end

      inventory_time = inventory_observed_at
      latest_stage_time = stages.values.filter_map { |stage| stage[:at] }.max || marker.created_at
      evidence_relation = if inventory_time && latest_stage_time < inventory_time
        "predates_inventory"
      else
        "unverified_lineage"
      end

      { status: status, data_id: marker.message.to_s.sub(/\ADataID created:\s*/, "").strip,
        registered_at: marker.created_at, last_stage_at: latest_stage_time,
        inventory_observed_at: inventory_time, evidence_relation: evidence_relation,
        registration_message_id: marker.id, truncated: truncated, stages: stages }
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
