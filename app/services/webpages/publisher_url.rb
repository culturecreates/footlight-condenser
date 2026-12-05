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

    def self.for_pages(webpages)
      pages = webpages.to_a.uniq(&:id)
      results = pages.index_with { |page| page.url if publisher_url?(page.url) }
      missing = pages.reject { |page| results[page] || page.resource_list_identity_pending? }
      return results.transform_keys(&:id) if missing.empty?

      counterparts = Webpage.where(website_id: missing.map(&:website_id).uniq,
        rdf_uri: missing.map(&:rdf_uri).uniq, rdfs_class_id: missing.map(&:rdfs_class_id).uniq,
        resource_list_identity_pending: false)
        .pluck(:website_id, :rdf_uri, :rdfs_class_id, :language, :url)
        .select { |_, _, _, _, url| publisher_url?(url) }
        .group_by { |website_id, rdf_uri, rdfs_class_id, _, _| [website_id, rdf_uri, rdfs_class_id] }

      missing.each do |page|
        options = Array(counterparts[[page.website_id, page.rdf_uri, page.rdfs_class_id]])
        same_language = options.select { |entry| entry[3] == page.language }.map(&:last).uniq
        all_urls = options.map(&:last).uniq
        # An ambiguous language/identity association must never guess a publisher URL.
        results[page] = same_language.one? ? same_language.first : (all_urls.one? ? all_urls.first : nil)
      end
      results.transform_keys(&:id)
    end
  end
end
