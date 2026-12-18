# frozen_string_literal: true

require "set"

module Health
  # Bounded date scope; exact counts inside it. No full Website assessments,
  # writes or live requests. Group by artifact, not registration or DataID.
  class ArtsdataAccounting
    DAYS = [7, 30, 90].freeze

    def self.call(websites:, days: 30, as_of: Time.current)
      raise ArgumentError, "Unsupported reporting window" unless DAYS.include?(days)

      sites = websites.reject { |site| site.test_copy_of_website_id.present? || site.seedurl.blank? }
      by_artifact = sites.group_by(&:seedurl)
      expectations = DeliveryExpectation.for_websites(sites, as_of: as_of)
      publications = Distillator::Publication.latest_for_websites(sites, as_of: as_of)
      current = publications.values.group_by(&:artifact).transform_values { |rows| rows.max_by { |row| [row.created_at, row.id] } }
      from = as_of - days.days
      rows = by_artifact.transform_values do |owners|
        { website_ids: owners.map(&:id).sort, name: owners.map(&:name).sort.join(" / "),
          client: owners.any? { |site| Distillator::Cohorts::Matcher.match?(site, "client_sites") },
          delivery_expectations: owners.map { |site| expectations.fetch(site.id).merge(website_id: site.id) },
          publication: current[owners.first.seedurl]&.evidence,
          messages: 0, counts: Hash.new(0), outcomes: Hash.new(0), latest: {},
          violations: 0, unknown_violation_counts: 0, nodes: Set.new, shapes: Hash.new(0),
          invalid_signatures: Set.new, incomplete_triple_messages: 0 }
      end
      Message.where(artifact: rows.keys, created_at: from..as_of).select(:id, :artifact, :created_at, :message, :publication_id).find_each do |message|
        row = rows.fetch(message.artifact)
        evidence = ArtsdataMessage.classify(message.message)
        stage, outcome = evidence.values_at(:stage, :outcome)
        row[:messages] += 1
        row[:counts][stage] += 1
        row[:outcomes]["#{stage}:#{outcome}"] += 1
        previous = row[:latest][stage]
        # Window totals retain all history, but latest stage evidence must
        # describe the latest publication, not the last callback to arrive.
        if message.publication_id == current[message.artifact]&.id &&
            (!previous || ([message.created_at, message.id] <=> [previous[:at], previous[:id]]) > 0)
          row[:latest][stage] = evidence.except(:nodes, :shapes, :signatures).merge(id: message.id, at: message.created_at)
          row[:latest][stage][:referenced_nodes] = evidence[:nodes].size if stage == "shacl_callback"
        end
        if stage == "shacl_callback" && outcome == "failed"
          row[:violations] += evidence[:violations].to_i
          row[:unknown_violation_counts] += 1 if evidence[:violations].nil?
          row[:nodes].merge(evidence[:nodes])
          evidence[:shapes].each { |shape| row[:shapes][shape] += 1 }
        elsif stage == "invalid_triples"
          row[:invalid_signatures].merge(evidence[:signatures])
          row[:incomplete_triple_messages] += 1 unless evidence[:signatures_complete]
        end
      end
      result = rows.map do |artifact, row|
        row.except(:nodes, :invalid_signatures).merge(artifact: artifact,
          distinct_referenced_nodes: row[:nodes].size,
          distinct_parsed_triples: row[:invalid_signatures].size)
      end
      result.sort_by! do |row|
        latest = row[:latest]
        urgent = row[:delivery_expectations].any? { |delivery| delivery[:state] == "overdue" } ||
          latest.dig("import_callback", :outcome) == "not_confirmed" || latest.dig("post_import_callback", :outcome) == "failed"
        review = latest.dig("shacl_callback", :outcome) == "failed" || row[:counts]["invalid_triples"].positive?
        [urgent ? 0 : review ? 1 : row[:messages].zero? ? 3 : 2,
          -latest.dig("shacl_callback", :referenced_nodes).to_i, -row[:distinct_referenced_nodes], -row[:violations],
          row[:client] ? 0 : 1, row[:name], row[:artifact]]
      end
      counts = Hash.new(0)
      outcomes = Hash.new(0)
      result.each do |row|
        row[:counts].each { |key, n| counts[key] += n }
        row[:outcomes].each { |key, n| outcomes[key] += n }
      end
      { from: from, through: as_of, days: days, scope: "configured_non_qa_artifacts",
        complete_history: false, dataset_lineage: "unverified", rows: result, counts: counts,
        outcomes: outcomes, messages: result.sum { |row| row[:messages] },
        distinct_referenced_nodes_site_local_sum: result.sum { |row| row[:distinct_referenced_nodes] } }
    end
  end
end
