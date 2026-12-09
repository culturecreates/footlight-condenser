# frozen_string_literal: true

module Health
  # Read-only projection of existing Artsdata webhook Messages into one export
  # attempt. DataID creation is the boundary: do not attach old SHACL failures
  # to a newer dataset, or confuse a successful import with SHACL conformance.
  class ArtsdataExportEvidence
    MAX_MESSAGES = 200

    def self.call(website:)
      new(website).call
    end

    def initialize(website)
      @website = website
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
          stages[:import] = { status: body.match?(/\bcode=>204\b/) ? "passed" : "failed",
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

      status = if stages.values.any? { |stage| stage[:status] == "failed" && stage != stages[:shacl] }
        "danger"
      elsif stages[:shacl][:status] == "failed"
        "caution"
      elsif stages.values.all? { |stage| stage[:status] == "passed" } && !truncated
        "good"
      else
        "unverified"
      end

      { status: status, data_id: marker.message.to_s.sub(/\ADataID created:\s*/, "").strip,
        registered_at: marker.created_at, registration_message_id: marker.id, truncated: truncated,
        stages: stages }
    end
  end
end
