# frozen_string_literal: true

module Webpages
  # Publisher navigation must not treat a Footlight/Artsdata RDF endpoint as
  # an HTML Event page. Reconcile only within the same website and RDF identity.
  class PublisherUrl
    INTERNAL_HOSTS = %w[kg.footlight.io kg.artsdata.ca].freeze

    def self.publisher_url?(url)
      uri = URI.parse(url.to_s)
      %w[http https].include?(uri.scheme) && uri.host.present? && !INTERNAL_HOSTS.include?(uri.host.downcase)
    rescue URI::InvalidURIError
      false
    end

    # Only recognized knowledge-graph endpoints may fall back to a matched
    # publisher Webpage. An opaque/invalid URL is not evidence of a source page.
    def self.rdf_endpoint_url?(url)
      uri = URI.parse(url.to_s)
      %w[http https].include?(uri.scheme) && INTERNAL_HOSTS.include?(uri.host&.downcase) &&
        uri.path.to_s.start_with?("/resource/") && uri.path.length > "/resource/".length
    rescue URI::InvalidURIError
      false
    end

    def self.canonical_identity(rdf_uri)
      JsonldGenerator.full_uri(rdf_uri.to_s)
    end

    def self.identity_variants(rdf_uri)
      full = canonical_identity(rdf_uri)
      [rdf_uri.to_s, full, full.sub(%r{\Ahttp://kg\.footlight\.io/resource/}, "footlight:")
        .sub(%r{\Ahttp://kg\.artsdata\.ca/resource/}, "adr:")].uniq
    end

    def self.for_pages(webpages)
      pages = webpages.to_a.uniq(&:id)
      results = pages.index_with { |page| page.url if publisher_url?(page.url) }
      missing = pages.select do |page|
        !results[page] && !page.resource_list_identity_pending? && rdf_endpoint_url?(page.url)
      end
      return results.transform_keys(&:id) if missing.empty?

      counterparts = Webpage.where(website_id: missing.map(&:website_id).uniq,
        rdf_uri: missing.flat_map { |page| identity_variants(page.rdf_uri) }.uniq,
        rdfs_class_id: missing.map(&:rdfs_class_id).uniq,
        resource_list_identity_pending: false)
        .pluck(:website_id, :rdf_uri, :rdfs_class_id, :language, :url)
        .select { |_, _, _, _, url| publisher_url?(url) }
        .group_by { |website_id, rdf_uri, rdfs_class_id, _, _| [website_id, canonical_identity(rdf_uri), rdfs_class_id] }

      missing.each do |page|
        options = Array(counterparts[[page.website_id, canonical_identity(page.rdf_uri), page.rdfs_class_id]])
        same_language = options.select { |entry| entry[3] == page.language }.map(&:last).uniq
        all_urls = options.map(&:last).uniq
        # An ambiguous language/identity association must never guess a publisher URL.
        results[page] = same_language.one? ? same_language.first : (all_urls.one? ? all_urls.first : nil)
      end
      results.transform_keys(&:id)
    end
  end
end
