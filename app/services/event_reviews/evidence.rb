# frozen_string_literal: true

require 'digest'
require 'json'

module EventReviews
  # Inspection only. Never calls a fetch, DSL executor, remote cache or refresh.
  # A successful transport, an operator opinion and an execution proof remain
  # distinct facts. Stored HTML is always rendered as escaped text by callers.
  class Evidence
    MAX_BYTES = 2_000_000
    MAX_TEXT = 24_000
    attr_reader :statement, :website, :documents, :snapshot, :version, :ownership, :linked_entities, :entity_context_error, :document_chain, :photo_evidence

    def initialize(statement, website: statement.webpage.website)
      @statement, @website = statement, website
      raise ArgumentError, 'Statement is outside this Website' unless statement.webpage.website_id == website.id && statement.source.website_id == website.id
      raise ArgumentError, 'Event Statement required' unless statement.webpage.rdfs_class.name == 'Event'
      @pages = website.webpages.event_pages.where(rdf_uri: identity_variants).order(:id).to_a
      @family = Statement.joins(:webpage).where(webpage_id: @pages.map(&:id), selected_individual: true)
        .includes(:webpage, source: :property).order(:id)
      @ownership = effective_ownership
      @documents = @pages.map { |page| inspect_page(page) }
      @document_chain = DocumentChain.new(statement)
      @photo_evidence = PhotoEvidence.new(statement) if ['Photo', 'Image'].include?(statement.source.property.label)
      @linked_entities = local_entity_context
      @snapshot = { 'statement_id' => statement.id, 'website_id' => website.id, 'identity' => statement.webpage.rdf_uri,
        'statement' => statement.attributes.slice('source_id', 'webpage_id', 'cache', 'status', 'manual', 'selected_individual', 'updated_at', 'fetch_provenance').as_json,
        'source' => source_snapshot, 'default_language' => website.default_language,
        'representations' => @pages.map { |page| page.attributes.slice('id', 'url', 'rdf_uri', 'language', 'resource_list_identity_pending').as_json },
        'selected_family' => @family.map { |row| row.attributes.slice('id', 'source_id', 'webpage_id', 'cache', 'manual', 'status', 'updated_at').as_json },
        'documents' => documents.map { |document| document.except(:text, :jsonld, :preview_truncated).deep_stringify_keys },
        **(photo_evidence ? { 'photo_evidence' => photo_evidence.snapshot } : {}),
        'additional_inputs' => document_chain.snapshot.deep_stringify_keys,
        'linked_entities' => linked_entities, 'entity_context_error' => entity_context_error, 'ownership' => ownership }
      @version = Digest::SHA256.hexdigest(JSON.generate(snapshot))
    end

    def positive_eligible?
      ownership == 'effective' && !statement.webpage.resource_list_identity_pending? &&
        snapshot.dig('source', 'expansion_error').blank? && entity_context_error.nil? &&
        documents.any? { |document| document[:webpage_id] == statement.webpage_id && document[:eligible] }
    end

    def binding
      document = documents.find { |item| item[:webpage_id] == statement.webpage_id }
      proof = statement.fetch_provenance.to_h.deep_stringify_keys
      proof = proof.key?('saved') ? (proof['saved'].is_a?(Hash) ? proof['saved'] : {}) : proof.except('attempt')
      primary = proof['primary'].is_a?(Hash) ? proof['primary'] : {}
      return 'Not recorded: compare the saved values manually' if primary['fingerprint'].blank?
      return 'Different saved document: this is not the extraction input' unless document && primary['fingerprint'] == document[:fingerprint] &&
        primary['identity'] == Digest::SHA256.hexdigest(statement.webpage.url)
      return 'Primary document matches; additional inputs are incomplete' if proof['dependencies_incomplete'] ||
        Array(proof['dependencies']).any?
      'Primary document fingerprint matches the recorded extraction input; semantic fidelity still requires review'
    end

    private

    def identity_variants
      Webpages::PublisherUrl.identity_variants(statement.webpage.rdf_uri)
    end

    def effective_ownership
      scope = @family.where(source_id: Source.where(property_id: statement.source.property_id, language: statement.source.language).select(:id))
      owners = Statements::EffectiveSelection.apply(scope, strict: true).pluck(:id)
      statement.selected_individual? && owners == [statement.id] ? 'effective' : 'conflicting_or_unselected'
    rescue Statements::EffectiveSelection::Conflict
      'conflicting_or_unselected'
    end

    def source_snapshot
      source = statement.source
      expansion = Dsl::LibraryExpander.call(source.algorithm_value.to_s)
      { 'id' => source.id, 'property_id' => source.property_id, 'language' => source.language, 'selected' => source.selected,
        'updated_at' => source.updated_at.as_json, 'algorithm_digest' => Digest::SHA256.hexdigest(source.algorithm_value.to_s),
        'expanded_digest' => Digest::SHA256.hexdigest(JSON.generate(expansion.fetch(:steps))),
        'property' => source.property.attributes.slice('label', 'uri', 'value_datatype', 'expected_class').as_json }
    rescue Dsl::LibraryExpander::Error => error
      { 'id' => source.id, 'updated_at' => source.updated_at.as_json,
        'algorithm_digest' => Digest::SHA256.hexdigest(source.algorithm_value.to_s), 'expansion_error' => error.class.name }
    end

    def inspect_page(page)
      base = { webpage_id: page.id, language: page.language, url: page.url, eligible: false }
      document = Distillator::CachedDocumentResolver.call(website: website, url: page.url, wringer: nil, local_only: true)
      return base.merge(state: 'unavailable', reason: 'No local saved capture. No fetch was attempted.') unless document
      metadata = base.merge(provider: document.provenance[:provider], provenance: document.provenance,
        cache_id: document.id, http_status: document.http_response_code,
        observed_at: document.successful_refresh&.iso8601(6), last_attempt_at: document.scrape_date&.iso8601(6), final_url: document.final_url)
      content = document.content
      return metadata.merge(state: 'unavailable', reason: 'Saved content is absent or exceeds the inspection limit.') unless content.is_a?(String) && content.present? && content.bytesize <= MAX_BYTES
      fingerprint = document.fingerprint
      parsed = Nokogiri::HTML.parse(content, nil, nil, Nokogiri::XML::ParseOptions::NONET | Nokogiri::XML::ParseOptions::RECOVER)
      title, script_count = parsed.at_css('title')&.text&.truncate(500), parsed.css('script').size
      blocks = parsed.css('script[type="application/ld+json"]').first(12).map do |node|
        begin
          value = JSON.parse(node.text)
          { valid: value.is_a?(Hash) || value.is_a?(Array), text: JSON.pretty_generate(value).truncate(MAX_TEXT), truncated: node.text.length > MAX_TEXT }
        rescue JSON::ParserError
          { valid: false, text: node.text.truncate(MAX_TEXT), truncated: node.text.length > MAX_TEXT }
        end
      end
      parsed.css('script,style,iframe,object,embed,template,noscript').remove
      text = (parsed.at_css('body') || parsed).text.gsub(/\s+/, ' ').strip
      signals = CaptureSignals.call(original_url: page.url, final_url: document.final_url, title: title, text: text, script_count: script_count)
      temporal = if page.id != statement.webpage_id || document.successful_refresh.nil? || statement.cache_refreshed.nil?
        'Relationship to this extraction is unknown or belongs to its counterpart.'
      elsif document.successful_refresh > statement.cache_refreshed
        'Retained capture is newer than the saved extraction timestamp; it is not automatically the extraction input.'
      else
        'Cache success timestamp is at or before extraction; only recorded fingerprints can establish the actual input.'
      end
      good = document.http_response_code.to_i.between?(200, 299) && document.successful_refresh.present?
      metadata.merge(state: good ? 'saved_success' : 'retained_failure', eligible: good, fingerprint: fingerprint,
        text: text.truncate(MAX_TEXT), preview_truncated: text.length > MAX_TEXT, signals: signals, title: title, temporal_relationship: temporal,
        jsonld: blocks, reason: good ? 'Saved successful response; visual completeness and current accuracy are not certified.' :
          'Latest HTTP attempt was unsuccessful; retained content is historical evidence, not a successful current capture.')
    rescue Distillator::CachedDocumentResolver::Unavailable, Nokogiri::XML::SyntaxError
      base.merge(state: 'unavailable', reason: 'Saved capture could not be inspected. No fetch was attempted.')
    end

    def local_entity_context
      return [] unless %w[Location Performed\ by Organized\ by].include?(statement.source.property.label)
      return [] if statement.cache.blank?
      value = JSON.parse(statement.cache)
      return [] if value.nil? || value == []
      entries = value.is_a?(Array) && value.first.is_a?(String) ? [value] : value
      raise ArgumentError unless entries.is_a?(Array) && entries.all? do |entry|
        entry.is_a?(Array) && entry.size >= 2 && entry.first(2).all? { |part| part.is_a?(String) } &&
          entry.drop(2).all? { |pair| pair.is_a?(Array) && pair.size == 2 && pair.all? { |part| part.is_a?(String) } }
      end
      uris = JsonUriWrapper.extract_uris_from_cache(statement.cache).uniq.first(20)
      uris.map do |uri|
        pages = Webpage.where(website_id: website.id, rdf_uri: Webpages::PublisherUrl.identity_variants(uri))
        rows = Statement.joins(source: :property).where(webpage_id: pages.select(:id), selected_individual: true)
          .where(properties: { label: ['Name', 'Address', 'Street Address', 'Address Locality', 'Address Region', 'Address Country', 'Latitude', 'Longitude'] })
          .includes(source: :property).order(:id)
        { 'uri' => uri, 'fields' => rows.map { |row| { 'label' => row.source.property.label, 'value' => row.cache,
          'status' => row.status, 'manual' => row.manual?, 'statement_id' => row.id, 'updated_at' => row.updated_at.as_json } } }
      end
    rescue JSON::ParserError, ArgumentError, TypeError
      @entity_context_error = 'Malformed saved entity value: linked metadata cannot be interpreted safely.'
      []
    end
  end
end
