# frozen_string_literal: true
require "rdf"
require "rdf/nquads"
require "rdf/normalize"
require "json/ld"

module BilingualAcceptance
  class Graph
    SCHEMA = "http://schema.org/"
    PREFIX = "http://kg.footlight.io/resource/"
    attr_reader :nodes, :site, :graph
    def initialize(nodes:, site:)
      @nodes, @site = nodes, site
      raise ArgumentError, "Expected expanded JSON-LD node array" unless nodes.is_a?(Array) && nodes.all? { |n| n.is_a?(Hash) && n["@id"].is_a?(String) }
      # Supplied exports are expanded; remote contexts must never be loaded.
      raise ArgumentError, "Remote/embedded contexts are not acceptance inputs" if contains_context?(nodes)
      @graph = RDF::Graph.new
      JSON::LD::Reader.new(JSON.generate(nodes), validate: true).each_statement { |statement| @graph << statement }
    end
    def roots
      nodes.select { |node| node.fetch("@id").start_with?("#{PREFIX}#{site}_") && !node.fetch("@id").include?("#") &&
        (Array(node["@type"]) & ["#{SCHEMA}Event", "#{SCHEMA}EventSeries"]).any? }.sort_by { |node| node.fetch("@id") }
    end
    def canonical = graph.dump(:normalize, algorithm: :rdfc10)
    def summary
      { "status" => "PASS", "root_identities" => roots.size, "nodes" => nodes.size, "triples" => graph.count,
        "root_types" => roots.flat_map { |n| n.fetch("@type") }.tally,
        "subevents" => roots.sum { |n| Array(n["#{SCHEMA}subEvent"]).size },
        "canonical_sha256" => Digest::SHA256.hexdigest(canonical), "export_timestamp" => "unknown" }
    end
    def urls(root)
      page_ids = Array(root["#{SCHEMA}mainEntityOfPage"]).filter_map { |value| value["@id"] }
      pages = page_ids.filter_map { |id| nodes.find { |node| node["@id"] == id } }
      (Array(root["#{SCHEMA}url"]).filter_map { |v| v["@id"] || v["@value"] } +
        pages.flat_map { |n| Array(n["#{SCHEMA}url"]).filter_map { |v| v["@id"] || v["@value"] } } +
        page_ids.map { |url| url.sub(/#WebPage\z/, "") }).uniq.sort
    end
    def compare(other)
      left, right = canonical.lines.sort, other.canonical.lines.sort
      missing, extra = left - right, right - left
      { "status" => missing.empty? && extra.empty? ? "PASS" : "FAIL", "missing" => missing, "extra" => extra,
        "missing_by_predicate" => predicate_counts(missing), "extra_by_predicate" => predicate_counts(extra),
        "missing_roots" => roots.map { |n| n["@id"] } - other.roots.map { |n| n["@id"] },
        "extra_roots" => other.roots.map { |n| n["@id"] } - roots.map { |n| n["@id"] } }
    end
    private
    def predicate_counts(lines)
      lines.flat_map { |line| RDF::NQuads::Reader.new(line).map { |statement| statement.predicate.to_s } }.tally.sort.to_h
    end
    def contains_context?(value)
      case value
      when Hash then value.key?("@context") || value.values.any? { |v| contains_context?(v) }
      when Array then value.any? { |v| contains_context?(v) }
      else false
      end
    end
  end
end
