# frozen_string_literal: true

require "digest"
require "time"

module Health
  # Related later operational receipts, not evidence of identical execution,
  # cause, semantic correctness, current origin health or incident resolution.
  # Read only selected, nonmanual Statements on the exact recorded identities.
  class TransitionOperationalOverlap
    def self.call(website_id:, findings:, as_of:)
      new(website_id, findings, as_of).call
    end

    def initialize(website_id, findings, as_of)
      @website_id, @findings, @as_of = website_id, findings, as_of
    end

    def call
      candidates = @findings.select { |finding| finding[:phase] == "statements" }
      return @findings if candidates.empty?

      # Bounded by the displayed findings and their recorded identity examples.
      # Query once, projecting only scalar provenance, not cached values.
      page_ids = candidates.flat_map { |finding| Array(finding[:example_webpage_ids]) }.uniq
      source_ids = candidates.filter_map { |finding| finding[:source_id] }.uniq
      rows = Statement.joins(:webpage, :source)
        .where(webpage_id: page_ids, source_id: source_ids, selected_individual: true, manual: false)
        .where(webpages: { website_id: @website_id }, sources: { website_id: @website_id })
        .pluck(:id, :webpage_id, :source_id, "sources.property_id", "webpages.url",
          Arel.sql("fetch_provenance #>> '{attempt,recorded_at}'"),
          Arel.sql("fetch_provenance #>> '{attempt,result}'"),
          Arel.sql("fetch_provenance #>> '{attempt,primary,result}'"))
        .group_by { |row| row.values_at(1, 2) }
      candidates.each { |finding| finding[:operational_overlap] = overlap(finding, rows) }
      @findings
    end

    private

    def overlap(finding, rows)
      ids = Array(finding[:example_webpage_ids]).uniq
      digests = finding.fetch(:example_webpage_identity_digests, {})
      at = Time.iso8601(finding.fetch(:observed_at))
      matched = ids.filter_map do |id|
        entries = rows.fetch([id, finding[:source_id]], [])
        next unless entries.one? && finding[:property_id]

        row = entries.first
        next unless row[3] == finding[:property_id] &&
          digests[id.to_s] == Digest::SHA256.hexdigest(row[4].to_s)

        row
      end
      later = matched.select do |row|
        attempted_at = recorded_time(row[5])
        attempted_at && attempted_at > at && attempted_at <= @as_of
      end
      failed = later.select { |row| row[6] == "failed" }
      saved = later.select { |row| row[6] == "saved" }
      { basis: "recorded_identity_examples", comparison_target: "current_stored_selected_statements",
        example_webpages: ids.size, matched_selected_webpages: matched.size,
        later_failed_webpages: failed.size, later_saved_webpages: saved.size,
        failed_statement_ids: failed.map(&:first).sort,
        saved_statement_ids: saved.map(&:first).sort,
        later_failed_primary_results: failed.map { |row| AttemptBreakdown.category(row[7]) }.tally,
        identity_examples_truncated: finding[:identity_examples_truncated] == true,
        execution_lineage: "unverified", same_cause: "unverified", semantic_recovery: "unverified" }
    end

    def recorded_time(value)
      Time.iso8601(value) if value.present?
    rescue ArgumentError, TypeError
      nil
    end
  end
end
