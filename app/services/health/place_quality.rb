# frozen_string_literal: true

module Health
  # Local saved-evidence maintenance census. Names never authorize identity merges.
  # Current references reuse Evidence's lifecycle and EffectiveSelection contracts.
  class PlaceQuality
    FIELDS = %w[Name alternateName Address Street\ Address Address\ Locality Address\ Region Address\ Country Postal\ Code Latitude Longitude].freeze
    ADDRESS = %w[Street\ Address Address\ Locality Address\ Region Address\ Country Postal\ Code].freeze

    def self.call(websites: Website.where(test_copy_of_website_id: nil), as_of: Time.current)
      new(websites, as_of).call
    end

    def initialize(websites, as_of)
      @websites, @as_of = websites.to_a, as_of
    end

    def call
      pages = Webpage.where(website_id: @websites.map(&:id), rdfs_class_id: RdfsClass.where(name: %w[Place PostalAddress]).select(:id)).to_a
      rows = Statement.joins(source: :property).where(webpage_id: pages.map(&:id), selected_individual: true,
        properties: { label: FIELDS }).where('sources.website_id = (SELECT website_id FROM webpages WHERE webpages.id = statements.webpage_id)')
      values = Statements::EffectiveSelection.apply(rows).includes(source: :property).group_by(&:webpage_id)
      address_pages = pages.group_by { |page| identity(page.rdf_uri) }
      references, unknown, complete = references_by_identity
      place_classes = RdfsClass.where(name: 'Place').pluck(:id)
      places = pages.select { |page| page.rdfs_class_id.in?(place_classes) }
      entries = places.group_by { |page| identity(page.rdf_uri) }.map do |uri, members|
        statements = members.flat_map { |page| values.fetch(page.id, []) }
        linked_addresses = statements.select { |row| row.source.property.label == 'Address' && row.status.in?(%w[ok updated]) }
          .flat_map { |row| links(row.cache) }
        statements += linked_addresses.flat_map { |key| address_pages.fetch(identity(key), []).flat_map { |page| values.fetch(page.id, []) } }
        by_field = statements.select { |row| row.status.in?(%w[ok updated]) && row.cache.present? }
          .group_by { |row| row.source.property.label }.transform_values { |group| group.map(&:cache).compact_blank.uniq.sort }
        names = by_field.fetch('Name', [])
        address = ADDRESS.to_h { |field| [field, by_field.fetch(field, [])] }
        coordinates = %w[Latitude Longitude].all? { |field| valid_coordinate?(by_field[field], field) }
        substantive = (ADDRESS + %w[Latitude Longitude]).any? { |field| by_field[field].present? }
        findings = []
        findings << 'missing_name' if names.empty?
        findings << 'name_only' if names.any? && !substantive
        findings << 'incomplete_address' unless %w[Address\ Locality Address\ Region Address\ Country].all? { |field| address[field].present? } &&
          (address['Street Address'].present? || address['Postal Code'].present?)
        findings << 'missing_or_invalid_coordinates' unless coordinates
        findings << 'conflicting_metadata' if (ADDRESS + %w[Latitude Longitude]).any? { |field| by_field.fetch(field, []).many? }
        { identity: uri, names: names, alternate_names: by_field.fetch('alternateName', []), address: address,
          coordinates_complete: coordinates, findings: findings, current_events: references.fetch(uri, []).uniq.size,
          webpage_ids: members.map(&:id).sort, representative_website_id: members.min_by(&:id).website_id, website_ids: members.map(&:website_id).uniq.sort,
          protected_statements: statements.select(&:manual?).map(&:id).uniq.size,
          unknown_statements: statements.count { |row| !row.status.in?(%w[ok updated missing]) },
          potential_duplicates: [] }
      end
      # Identical name + locality is review evidence only. Missing locality is not
      # sufficient evidence to nominate a homonym as a duplicate.
      entries.each do |entry|
        locality = entry[:address]['Address Locality'].map(&:downcase)
        next if locality.empty?
        entry[:potential_duplicates] = entries.reject { |other| other == entry }.select do |other|
          (entry[:names].map(&:downcase) & other[:names].map(&:downcase)).any? &&
            (locality & other[:address]['Address Locality'].map(&:downcase)).any?
        end.map { |other| other[:identity] }.sort
      end
      entries.sort_by! { |entry| [-entry[:current_events], entry[:findings].include?('missing_name') ? 0 : 1, entry[:names].first.to_s.downcase, entry[:identity]] }
      incomplete = entries.select { |entry| entry[:findings].any? }
      referenced_incomplete = incomplete.select { |entry| entry[:current_events].positive? }
      affected_events = referenced_incomplete.flat_map { |entry| references.fetch(entry[:identity], []) }.uniq
      referenced_name_only = referenced_incomplete.select { |entry| entry[:findings].include?('name_only') }
      { as_of: @as_of.iso8601(6), basis: 'saved_evidence', purpose: 'maintenance_not_incidents', websites: @websites.size,
        place_identities: entries.size, incomplete_identities: incomplete.size,
        incomplete_with_current_references: referenced_incomplete.size, affected_current_events: affected_events.size,
        incomplete_without_known_current_references: incomplete.size - referenced_incomplete.size,
        name_only_with_current_references: referenced_name_only.size,
        name_only_affected_current_events: referenced_name_only.flat_map { |entry| references.fetch(entry[:identity], []) }.uniq.size,
        distinct_current_events_referencing_local_places: entries.flat_map { |entry| references.fetch(entry[:identity], []) }.uniq.size,
        current_reference_scope_complete: complete, unclassified_location_statements: unknown, places: entries,
        limitations: ['External-only Places without local Webpages are outside metadata coverage.',
          'Current references use saved Dates/inventory evidence; unknown lifecycle is not assumed current.',
          'Incomplete metadata is maintenance evidence, not a requirement to fetch or publish.',
          'No known current references does not prove a Place is historical; do not infer urgency or require enrichment from incompleteness alone.'] }
    end

    private

    def identity(uri) = Webpages::PublisherUrl.canonical_identity(uri)

    def links(cache, strict: false)
      JsonUriWrapper.extract_uris_from_cache(cache).reject { |uri| JsonUriWrapper.invalid_uri?(uri) }.map { |uri| identity(uri) }.uniq
    rescue StandardError
      raise if strict
      []
    end

    def valid_coordinate?(values, field)
      return false unless values&.one?
      value = Float(values.first, exception: false)
      value && value.finite? && value.between?(*(field == 'Latitude' ? [-90, 90] : [-180, 180]))
    end

    def references_by_identity
      references = Hash.new { |hash, key| hash[key] = [] }
      unknown = 0
      complete = true
      @websites.each do |website|
        evidence = Evidence.new(website: website, as_of: @as_of)
        complete &&= evidence.complete_sample?
        by_page = evidence.current_resolved.flat_map { |key, members| members.map { |page| [page.id, identity(key)] } }.to_h
        scope = Statement.joins(source: :property).where(webpage_id: by_page.keys, selected_individual: true,
          sources: { website_id: website.id }, properties: { label: 'Location', rdfs_class_id: RdfsClass.where(name: 'Event').select(:id) })
        Statements::EffectiveSelection.apply(scope).find_each do |row|
          begin
            JSON.parse(row.cache.to_s)
            links(row.cache, strict: true).each { |uri| references[uri] << by_page.fetch(row.webpage_id) }
          rescue JSON::ParserError, TypeError, NoMethodError
            unknown += 1
          end
        end
      end
      [references, unknown, complete]
    end
  end
end
