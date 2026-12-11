# frozen_string_literal: true

require "cgi"
require "digest"

module Health
  # Classify retained webhook text, not delivery executions. Unknown formats
  # remain counted. Never return full message bodies or infer dataset lineage.
  module ArtsdataMessage
    def self.classify(body)
      body = body.to_s
      case body
      when /\ADataID created:/
        { stage: "dataset_registration", outcome: "recorded" }
      when /\A(?:Passed|Failed) SHACL\b/i
        shacl(body)
      when /\AArtsdata import result:/i
        { stage: "import_callback", outcome: DeliveryReceipt.import_passed?(body) ? "passed" : "not_confirmed", http_code: http_code(body) }
      when /\AArtsdata post import SPARQLs result:/i
        failed = body[/Failed SPARQLs:\s*([^"]*)"/i, 1]
        outcome = if http_code(body) == 204 && failed && failed.strip.empty?
          "passed"
        elsif (http_code(body) && http_code(body) != 204) || (failed && !failed.strip.empty?)
          "failed"
        else
          "unverified"
        end
        { stage: "post_import_callback", outcome: outcome, http_code: http_code(body) }
      when /\AArtsdata pre-import SPARQLs result:/i
        result(body, "pre_import")
      when /\AArtsdata provenance data added\./i
        result(body, "provenance")
      when /\AFound \d+ invalid triples? in graph\b/i
        invalid_triples(body)
      when /\AAuto-refresh requested\b/i
        { stage: "auto_refresh", outcome: "requested" }
      when /\AMinting requested\b/i
        { stage: "minting", outcome: "requested" }
      when /\ARelinked core events whose URI changed in graph\b/i
        { stage: "core_event_relink", outcome: "reported" }
      when /\AUnlinked core event series whose URI is now a single event in graph\b/i
        { stage: "core_series_unlink", outcome: "reported" }
      else
        { stage: "unclassified", outcome: "unverified" }
      end
    end

    def self.http_code(body)
      body[/\A[^:\r\n]+:\s*\{\s*:code\s*=>\s*(\d{3})(?=[,\s}])/, 1]&.to_i ||
        body[/\AArtsdata provenance data added\.\s*\{\s*:code\s*=>\s*(\d{3})(?=[,\s}])/i, 1]&.to_i
    end

    def self.result(body, stage)
      code = http_code(body)
      { stage: stage, outcome: code == 204 ? "passed" : code ? "failed" : "unverified", http_code: code }
    end

    def self.shacl(body)
      passed = body.match?(/\APassed SHACL\b/i)
      shape_text = body[/\bin shapes:\s*(.*?)\s+for nodes:/i, 1].to_s
      node_text = body.split(/\bfor nodes:\s*/i, 2)[1].to_s
      { stage: "shacl_callback", outcome: passed ? "passed" : "failed",
        violations: passed ? 0 : body[/\bwith\s+(\d+)\s+violations?\b/i, 1]&.to_i,
        shapes: shape_text.scan(%r{https?://kg\.artsdata\.ca/shacl/[^\s,]+}).uniq,
        nodes: node_text.scan(%r{https?://kg\.footlight\.io/resource/[^\s,]+}).uniq }
    end

    def self.invalid_triples(body)
      count = body[/\AFound (\d+) invalid triples?/i, 1].to_i
      # Parse only the observed RDF::Statement URI/URI/URI serialization.
      # Object addresses are hashed, never exposed in summary output. Do not
      # claim a distinct count for an incomplete or unsupported serialization.
      decoded = CGI.unescapeHTML(body)
      triples = decoded.scan(/RDF::Statement:0x[0-9a-f]+\(<([^<>\r\n]+)>\s+<([^<>\r\n]+)>\s+<([^<>\r\n]+)>\s+\.\)/i)
      signatures = triples.map { |terms| Digest::SHA256.hexdigest(terms.join("\0")) }.uniq
      { stage: "invalid_triples", outcome: body.match?(/Percent-encoding their URIs/i) ? "correction_reported" : "reported",
        reported_triples: count, signatures: signatures, signatures_complete: triples.size == count }
    end
  end
end
