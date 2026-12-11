# frozen_string_literal: true

module EntityLinking
  # Explicit reviewed local metadata only; never consumes a Google response.
  # Records the independently verified source and an idempotent operation receipt.
  class PlaceWriter
    Conflict = Class.new(StandardError)
    FIELDS = { 'Name' => ['Place', 'name'], 'alternateName' => ['Place', 'alternateName'],
      'Street Address' => ['PostalAddress', 'streetAddress'], 'Address Locality' => ['PostalAddress', 'addressLocality'],
      'Address Region' => ['PostalAddress', 'addressRegion'], 'Address Country' => ['PostalAddress', 'addressCountry'],
      'Postal Code' => ['PostalAddress', 'postalCode'], 'Latitude' => ['Place', 'latitude'], 'Longitude' => ['Place', 'longitude'] }.freeze
    GOOGLE_HOST = /(?:\A|\.)(?:google\.[a-z.]+|googleapis\.com|googleusercontent\.com|gstatic\.com|goo\.gl|g\.page)\z/i

    def self.create(website:, request_key:, fields:, metadata_source:, independent_verified:, allow_incomplete: false, google_place_id: nil)
      new(website).create(request_key, fields, metadata_source, independent_verified, allow_incomplete, google_place_id)
    end

    def self.metadata_pages(uri, website: nil)
      pages = Webpage.joins(:website).where(rdf_uri: Webpages::PublisherUrl.identity_variants(uri), rdfs_class_id: RdfsClass.where(name: 'Place').select(:id))
      website&.test_copy_of_website_id ? pages.where(website_id: website.id) : pages.where(websites: { test_copy_of_website_id: nil })
    end

    def self.metadata_version(uri, website: nil)
      pages = metadata_pages(uri, website: website)
      rows = Statement.where(webpage_id: pages.select(:id), selected_individual: true).order(:id)
      Digest::SHA256.hexdigest(JSON.generate([pages.order(:id).pluck(:id, :rdf_uri, :language), rows.pluck(:id, :cache, :manual, :status, :source_id, :updated_at).as_json]))
    end

    def self.enrich(website:, resource_uri:, request_key:, expected_version:, fields:, metadata_source:, independent_verified:)
      new(website).enrich(resource_uri, request_key, expected_version, fields, metadata_source, independent_verified)
    end

    def enrich(uri, request_key, expected_version, fields, metadata_source, independent_verified)
      values = validate_fields(fields, metadata_source, independent_verified)
      raise ArgumentError, 'At least one independent metadata value is required' if values.empty?
      raise ArgumentError, 'Invalid request key' unless request_key.to_s.match?(GooglePlaces::TOKEN)
      digest = Digest::SHA256.hexdigest(JSON.generate([uri, expected_version, values, metadata_source]))
      attempts = 0
      begin
        EntityReviewOperation.transaction(requires_new: true) do
          if (previous = EntityReviewOperation.find_by(request_key: request_key))
            raise Conflict, 'Request key belongs to another operation' unless previous.kind == 'enrich_place' && previous.website_id == @website.id && previous.input_digest == digest
            next previous
          end
          @website.lock!
          pages = self.class.metadata_pages(uri, website: @website).order(:id).lock.to_a
          page = pages.find { |member| member.website_id == @website.id }
          raise Conflict, 'Place is outside this Website scope' unless page
          raise Conflict, 'Place metadata changed; review again' unless self.class.metadata_version(uri, website: @website) == expected_version
          rows = Statement.where(webpage_id: pages.map(&:id), selected_individual: true).includes(source: :property).order(:id).lock.to_a
          receipt = EntityReviewOperation.create!(website: @website, request_key: request_key, kind: 'enrich_place', input_digest: digest,
            resource_uri: page.rdf_uri, before_state: { statement_ids: rows.map(&:id) },
            details: { metadata_source: metadata_source, provenance: 'independently_verified', fields: values.keys })
          values.each do |label, value|
            klass, predicate = FIELDS.fetch(label)
            matches = rows.select { |row| row.source.property.label == label && row.source.property.rdfs_class.name == klass &&
              row.source.property.uri == "http://schema.org/#{predicate}" && (!%w[Name alternateName].include?(label) || row.source.language.in?(['', @website.default_language])) }
            next if matches.any? && matches.all? { |row| row.cache == value }
            raise Conflict, "Existing #{label} needs review; no protected value was overwritten" if matches.any? { |row| row.manual? || row.cache.present? } || matches.many?
            if matches.one?
              matches.first.update!(cache: value, manual: true)
              matches.first.update!(status: 'ok', status_origin: 'Native entity review')
            else
              write_field(page, label, value)
            end
          end
          receipt.update!(after_state: { metadata_version: self.class.metadata_version(uri, website: @website) })
          receipt
        end
      rescue ActiveRecord::RecordNotUnique
        attempts += 1
        retry if attempts < 3
        raise Conflict, 'Concurrent enrichment requires review; retry the same request key'
      end
    end

    def initialize(website)
      @website = website
    end

    def create(request_key, fields, metadata_source, independent_verified, allow_incomplete, google_place_id)
      values = validate_fields(fields, metadata_source, independent_verified)
      raise ArgumentError, 'Name is required' if values['Name'].blank?
      raise ArgumentError, 'Explicit incomplete Place approval required' unless complete?(values) || allow_incomplete == true
      raise ArgumentError, 'Invalid request key' unless request_key.to_s.match?(GooglePlaces::TOKEN)
      raise ArgumentError, 'Invalid Google identifier' if google_place_id.present? && !GooglePlaces::ID.match?(google_place_id)
      payload = { values: values, metadata_source: metadata_source, allow_incomplete: allow_incomplete, google_place_id: google_place_id.presence }
      digest = Digest::SHA256.hexdigest(JSON.generate(payload))
      attempts = 0
      begin
        EntityReviewOperation.transaction(requires_new: true) do
          if (previous = EntityReviewOperation.find_by(request_key: request_key))
            raise Conflict, 'Request key belongs to another operation' unless previous.kind == 'create_place' && previous.website_id == @website.id && previous.input_digest == digest
            next previous
          end
          @website.lock!
          receipt = EntityReviewOperation.create!(request_key: request_key, website: @website, kind: 'create_place', input_digest: digest,
            details: { metadata_source: metadata_source, provenance: 'independently_verified', fields: values.keys })
          identifier = existing_google_identifier(google_place_id) if google_place_id.present?
          if identifier
            raise Conflict, 'Recorded identity needs review; no duplicate was created' unless Webpage.where(rdf_uri: Webpages::PublisherUrl.identity_variants(identifier.resource_uri), rdfs_class: RdfsClass.where(name: 'Place')).exists?
            receipt.update!(resource_uri: identifier.resource_uri, details: receipt.details.merge('reused_identifier' => true))
            next receipt
          end
          uri = "footlight:#{SecureRandom.uuid}"
          EntityExternalIdentifier.create!(provider: 'google_places', value: google_place_id, resource_uri: uri) if google_place_id.present?
          page = @website.webpages.create!(url: uri, rdf_uri: uri, language: @website.default_language,
            rdfs_class: RdfsClass.find_by!(name: 'Place'))
          values.each { |label, value| write_field(page, label, value) }
          receipt.update!(resource_uri: uri, after_state: { webpage_ids: [page.id] }, details: receipt.details.merge('incomplete' => !complete?(values)))
          receipt
        end
      rescue ActiveRecord::RecordNotUnique
        attempts += 1
        retry if attempts < 3
        raise Conflict, 'Concurrent creation could not be reconciled; retry with the same request key'
      end
    end

    private

    def existing_google_identifier(id)
      existing = EntityExternalIdentifier.find_by(provider: 'google_places', value: id)
      return existing if existing
      rows = Statement.joins(:webpage, source: :property).where(selected_individual: true, status: %w[ok updated],
        webpages: { rdfs_class_id: RdfsClass.where(name: 'Place').select(:id), website_id: Website.where(test_copy_of_website_id: nil).select(:id) },
        properties: { label: 'Same As', rdfs_class_id: RdfsClass.where(name: 'Place').select(:id) }).where('sources.website_id = webpages.website_id')
        .where('statements.cache LIKE ?', "%#{ActiveRecord::Base.sanitize_sql_like(id)}%")
      matches = rows.filter_map do |row|
        entries = JsonUriWrapper.build_json_from_anyURI(row.cache)
        found = entries.any? do |entry|
          entry[:search] == "Google Place #{id}" && entry[:links].any? do |link|
            uri = URI.parse(link[:uri].to_s)
            uri.is_a?(URI::HTTP) && GOOGLE_HOST.match?(uri.host.to_s)
          rescue URI::InvalidURIError
            false
          end
        end
        Webpages::PublisherUrl.canonical_identity(row.webpage.rdf_uri) if found
      end.uniq
      raise Conflict, 'Several existing Place identities claim this Google identifier' if matches.many?
      EntityExternalIdentifier.create!(provider: 'google_places', value: id, resource_uri: matches.first) if matches.one?
    end

    def validate_fields(fields, metadata_source, independent_verified)
      raise ArgumentError, 'Independent metadata verification is required' unless independent_verified == true
      uri = URI.parse(metadata_source.to_s)
      raise ArgumentError, 'Use an independent HTTP source without credentials' unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? && !GOOGLE_HOST.match?(uri.host)
      raise ArgumentError, 'Unknown or provider-derived metadata fields' unless fields.is_a?(Hash) && (fields.keys - FIELDS.keys).empty?
      values = fields.reject { |_key, value| value.blank? }.sort.to_h
      raise ArgumentError, 'Invalid field value' unless values.values.all? { |value| value.is_a?(String) && value.strip.present? && value.length <= 2000 }
      values.transform_values!(&:strip)
      %w[Latitude Longitude].each do |label|
        next unless values.key?(label)
        value = Float(values.fetch(label), exception: false)
        raise ArgumentError, 'Invalid coordinate' unless value && value.finite? && value.between?(*(label == 'Latitude' ? [-90, 90] : [-180, 180]))
      end
      values
    rescue URI::InvalidURIError
      raise ArgumentError, 'Invalid independent metadata source'
    end

    def complete?(values)
      %w[Name Address\ Locality Address\ Region Address\ Country Latitude Longitude].all? { |label| values[label].present? } &&
        (values['Street Address'].present? || values['Postal Code'].present?)
    end

    def write_field(page, label, value)
      klass, predicate = FIELDS.fetch(label)
      property = Property.find_by!(rdfs_class: RdfsClass.find_by!(name: klass), label: label, uri: "http://schema.org/#{predicate}")
      language = %w[Name alternateName].include?(label) ? @website.default_language : ''
      source = @website.sources.where(property: property, selected: true, language: language).order(:id).first ||
        @website.sources.create!(property: property, selected: true, language: language, label: 'Native reviewed entity', algorithm_value: 'manual=')
      row = page.statements.create!(source: source, cache: value, status: 'ok', manual: true, selected_individual: true,
        status_origin: 'Native entity review')
      # The existing cache-change callback marks new values updated; explicit
      # review then marks the validated metadata ok without bypassing callbacks.
      row.update!(status: 'ok', status_origin: 'Native entity review')
    end
  end
end
