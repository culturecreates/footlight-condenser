# frozen_string_literal: true

module EntityLinking
  # Interactive candidate discovery only: never call automatic matching, accept
  # a candidate, create a resource, or update a Statement. No fallback provider.
  class Search
    PROVIDERS = %w[Footlight Artsdata Wikidata].freeze
    CLASSES = %w[Place Person Organization].freeze
    WIKIDATA_TYPES = { "Place" => "Q17350442", "Person" => "Q5", "Organization" => "Q43229" }.freeze
    WIKIDATA_URL = "https://wikidata.reconci.link/en/api"
    LIMIT = 50
    LOCAL_SCAN_LIMIT = 500

    def self.call(provider:, entity_class:, query:, city: "", province: "", artsdata_url:)
      raise ArgumentError, "Invalid entity search" unless PROVIDERS.include?(provider) && CLASSES.include?(entity_class) &&
        query.is_a?(String) && query.strip.length.between?(2, 200) && [city, province].all? { |v| v.is_a?(String) && v.length <= 100 }

      new(provider, entity_class, query.strip, city.strip, province.strip, artsdata_url).call
    end

    def initialize(provider, entity_class, query, city, province, artsdata_url)
      @provider, @entity_class, @query, @city, @province, @artsdata_url = provider, entity_class, query, city, province, artsdata_url
    end

    def call
      @provider == "Footlight" ? local : remote
    rescue StandardError => error
      Rails.logger.warn(event: "entity_linking.search_failed", provider: @provider, error_class: error.class.name)
      { status: "failed", candidates: [], truncated: false }
    end

    private

    def local
      pattern = "%#{ActiveRecord::Base.sanitize_sql_like(@query.downcase)}%"
      rows = Statement.joins(:webpage, source: :property).where(status: %w[ok updated], selected_individual: true,
        sources: { selected: true }, properties: { label: %w[Name alternateName], rdfs_class_id: RdfsClass.where(name: @entity_class).select(:id) })
        .where(webpages: { rdfs_class_id: RdfsClass.where(name: @entity_class).select(:id) })
        .where("sources.website_id = webpages.website_id").where("LOWER(statements.cache) LIKE ?", pattern)
        .order(Arel.sql(Statement.sanitize_sql_array(["CASE WHEN LOWER(statements.cache) = ? THEN 0 ELSE 1 END", @query.downcase])), :id)
        .limit(LOCAL_SCAN_LIMIT + 1).pluck("statements.cache", "webpages.rdf_uri", "webpages.id")
      truncated = rows.size > LOCAL_SCAN_LIMIT
      rows = rows.first(LOCAL_SCAN_LIMIT)
      uris = rows.map { |row| row[1] }.uniq
      pages = Webpage.where(rdf_uri: uris, rdfs_class_id: RdfsClass.where(name: @entity_class).select(:id)).pluck(:id, :rdf_uri)
      context = Statement.joins(source: :property).where(webpage_id: pages.map(&:first), selected_individual: true, status: %w[ok updated],
        properties: { label: ["Name", "Disambiguating Description", "Address", "Street Address", "Address Locality", "Address Region"] })
        .pluck(:webpage_id, "properties.label", :cache).group_by(&:first)
      by_uri = pages.group_by(&:last)
      candidates = rows.group_by { |row| row[1] }.filter_map do |uri, matches|
        next if uri.blank? || JsonUriWrapper.invalid_uri?(uri)

        metadata = by_uri.fetch(uri, []).flat_map { |id, _| context.fetch(id, []) }
        names = metadata.select { |_, label, _| label == "Name" }.map(&:last).compact_blank.uniq
        description = metadata.reject { |_, label, _| label == "Name" }.map(&:last).compact_blank.uniq.join(" · ")
        { uri: uri, name: names.first || matches.first[0], matched_names: matches.map(&:first).uniq,
          description: description, match: nil, score: nil }
      end
      # Geography is a preference, never exclusion. Exact alternate names are
      # still searchable, and same-name Places remain separate URI candidates.
      candidates.sort_by! do |candidate|
        exact = candidate[:matched_names].any? { |name| name.casecmp?(@query) }
        context = [candidate[:name], candidate[:description]].join(" ").downcase
        geographic = @entity_class == "Place" ? [@city, @province].reject(&:blank?).count { |part| context.include?(part.downcase) } : 0
        [exact ? 0 : 1, -geographic, candidate[:name].downcase, candidate[:uri]]
      end
      result(candidates, truncated)
    end

    def remote
      endpoint, query, structured = if @provider == "Artsdata"
        properties = []
        if @entity_class == "Place"
          properties << { pid: "schema:address/schema:addressRegion", v: @province } if @province.present?
          properties << { pid: "schema:address/schema:addressLocality", v: @city } if @city.present?
        end
        if properties.any?
          [@artsdata_url, { queries: { q0: { query: @query, type: "schema:Place", properties: properties, limit: LIMIT } }.to_json }, true]
        else
          [@artsdata_url, { query: @query, type: @entity_class, limit: LIMIT }, false]
        end
      else
        # Wikidata has no equivalent verified address property contract here.
        # Show geographic context as editable search text, only for Places.
        term = @entity_class == "Place" ? [@query, @city, @province].compact_blank.join(" ") : @query
        [WIKIDATA_URL, { query: term, type: WIKIDATA_TYPES.fetch(@entity_class), limit: LIMIT }, false]
      end
      response = HTTParty.get(endpoint, query: query, timeout: 10)
      raise "Reconciliation HTTP failure" unless response.code.to_i == 200

      payload = response.parsed_response
      hits = structured ? payload.fetch("q0").fetch("result") : payload.fetch("result")
      raise "Invalid reconciliation response" unless hits.is_a?(Array)

      candidates = hits.map do |hit|
        raise "Invalid reconciliation candidate" unless hit.is_a?(Hash) && hit["name"].is_a?(String) && hit["name"].present? && hit["id"].is_a?(String)
        uri = remote_uri(hit["id"])
        raise "Invalid reconciliation candidate URI" unless uri

        { uri: uri, name: hit["name"], description: Array(hit["description"]).select { |part| part.is_a?(String) }.join(" · "),
          match: hit["match"].in?([true, false]) ? hit["match"] : nil, score: hit["score"].is_a?(Numeric) ? hit["score"] : nil }
      end.uniq { |candidate| candidate[:uri] }
      result(candidates, hits.size >= LIMIT)
    end

    def remote_uri(id)
      if @provider == "Wikidata"
        key = id.sub(%r{\Ahttps?://www\.wikidata\.org/entity/}, "")
        return "http://www.wikidata.org/entity/#{key}" if key.match?(/\AQ[1-9]\d*\z/)
      else
        key = id.sub(%r{\Ahttps?://kg\.artsdata\.ca/resource/}, "")
        return "http://kg.artsdata.ca/resource/#{key}" if key.match?(/\A[A-Za-z0-9_.~-]+\z/)
      end
      nil
    end

    def result(candidates, truncated)
      { status: "completed", candidates: candidates.first(LIMIT), truncated: truncated || candidates.size > LIMIT }
    end
  end
end
