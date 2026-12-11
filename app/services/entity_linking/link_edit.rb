# frozen_string_literal: true

module EntityLinking
  # Explicit single-Statement decisions, preserving the existing manual marker
  # representation. This does not reconcile, refresh, pair or publish anything.
  class LinkEdit
    Conflict = Class.new(StandardError)
    STATE = %w[cache status status_origin cache_refreshed cache_changed manual selected_individual fetch_provenance].freeze
    CLASSES = { 'Location' => %w[Place], 'Performed by' => %w[Person Organization], 'Organized by' => %w[Person Organization] }.freeze

    def self.version(statement)
      website = statement.webpage.website
      family = family(statement)
      digest(website_id: website.id, default_language: website.default_language, identity: statement.webpage.rdf_uri,
        webpage_id: statement.webpage_id, source_id: statement.source_id, source_updated_at: statement.source.updated_at,
        family: family.order(:id).map { |row| [row.id, state(row)] })
    end

    def self.call(website:, statement_id:, request_key:, expected_version:, action:, entity_class: nil, uri: nil, label: nil,
      edit_reviewed: false, undo_operation_id: nil)
      raise ArgumentError, 'Invalid request key' unless GooglePlaces::TOKEN.match?(request_key.to_s)
      raise ArgumentError, 'Invalid link action' unless %w[add_link remove_link undo_link].include?(action)
      payload = { website_id: website.id, statement_id: statement_id.to_i, expected_version: expected_version,
        action: action, entity_class: entity_class, uri: uri, label: label, edit_reviewed: edit_reviewed, undo_operation_id: undo_operation_id }
      input_digest = digest(payload)
      attempts = 0
      begin
        EntityReviewOperation.transaction(requires_new: true) do
          if (previous = EntityReviewOperation.find_by(request_key: request_key))
            raise Conflict, 'Request key belongs to another decision' unless previous.input_digest == input_digest
            next previous
          end
          website.lock!
          row = Statement.includes(:webpage, source: :property).find(statement_id)
          row.webpage.lock!
          row.lock!
          row.source.lock!
          eligible!(row, website)
          raise Conflict, 'Statement evidence changed; reload before editing' unless version(row) == expected_version
          raise Conflict, 'Explicit reviewed-Statement approval required' if row.manual? && edit_reviewed != true
          before = state(row)
          operation = EntityReviewOperation.create!(website: website, statement: row, request_key: request_key,
            kind: action, input_digest: input_digest, resource_uri: row.webpage.rdf_uri, before_state: before,
            details: { source_id: row.source_id, webpage_id: row.webpage_id })
          if action == 'undo_link'
            prior = EntityReviewOperation.find_by!(id: undo_operation_id, statement_id: row.id, website_id: website.id)
            raise Conflict, 'Only a matching unchanged link decision can be undone' unless prior.kind.in?(%w[add_link remove_link]) && before == prior.after_state &&
              identity(prior.resource_uri) == identity(row.webpage.rdf_uri) && prior.details['source_id'] == row.source_id && prior.details['webpage_id'] == row.webpage_id
            # Audited exact restoration of this Statement only; no Date or
            # identity writes. Normal save callbacks would change review history.
            row.update_columns(prior.before_state.merge('updated_at' => Time.current))
            operation.update!(details: { undoes_operation_id: prior.id })
          else
            raise ArgumentError, 'Entity class does not fit this property' unless CLASSES.fetch(row.source.property.label).include?(entity_class)
            raise ArgumentError, 'Invalid label' unless label.is_a?(String) && label.strip.present? && label.length <= 500
            target = identity(uri)
            candidate!(target, entity_class, website) if action == 'add_link'
            entries = parse(row.cache)
            effective = JsonUriWrapper.extract_uris_from_cache(row.cache).map { |value| identity(value) }
            changed = action == 'add_link' ? !effective.include?(target) : effective.include?(target)
            if changed
              automatic = entries.reject { |entry| %w[Manually\ added Manually\ deleted].include?(entry[0]) }
                .flat_map { |entry| entry.drop(2) }.select { |pair| identity(pair[1]) == target }.map(&:last).uniq
              entries.each do |entry|
                next unless %w[Manually\ added Manually\ deleted].include?(entry[0])
                entry.replace(entry.first(2) + entry.drop(2).reject { |pair| identity(pair[1]) == target })
              end
              entries.reject! { |entry| %w[Manually\ added Manually\ deleted].include?(entry[0]) && entry.size == 2 }
              marker = action == 'add_link' ? 'Manually added' : 'Manually deleted'
              targets = action == 'remove_link' ? automatic : (automatic.empty? ? [target] : [])
              targets.each do |spelling|
                entry = entries.find { |value| value[0] == marker && value[1] == entity_class }
                entry ? entry << [label.strip, spelling] : entries << [marker, entity_class, [label.strip, spelling]]
              end
              row.update!(cache: JSON.generate(entries), manual: true)
              row.update!(status: 'ok', status_origin: 'Native entity review')
            end
          end
          operation.update!(after_state: state(row.reload))
          operation
        end
      rescue ActiveRecord::RecordNotUnique
        attempts += 1
        retry if attempts < 3
        raise Conflict, 'Concurrent decision could not be reconciled; retry the same request key'
      end
    end

    def self.eligible!(row, website)
      raise Conflict, 'Statement is outside the intended Event scope' unless row.webpage.website_id == website.id && row.source.website_id == website.id &&
        row.webpage.rdfs_class.name == 'Event' && row.source.property.rdfs_class.name == 'Event' &&
        CLASSES.key?(row.source.property.label) && row.selected_individual? && !row.webpage.resource_list_identity_pending?
      identity(row.webpage.rdf_uri)
      owners = Statements::EffectiveSelection.apply(family(row), strict: true).pluck(:id)
      raise Conflict, 'Effective Statement ownership is uncertain or belongs to a counterpart' unless owners == [row.id]
    rescue ArgumentError
      raise Conflict, 'Event identity requires review'
    rescue Statements::EffectiveSelection::Conflict
      raise Conflict, 'Conflicting selected language evidence requires review'
    end

    def self.family(row)
      Statement.joins(:webpage).where(source_id: row.source_id, selected_individual: true,
        webpages: { website_id: row.webpage.website_id, rdf_uri: Webpages::PublisherUrl.identity_variants(row.webpage.rdf_uri) })
    end

    def self.state(row)
      row.attributes.slice(*STATE).transform_values { |value| value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone) ? value.iso8601(6) : value.as_json }
    end

    def self.digest(value)
      canonical = lambda do |item|
        case item
        when Hash then item.stringify_keys.sort.to_h.transform_values { |entry| canonical.call(entry) }
        when Array then item.map { |entry| canonical.call(entry) }
        when Time, ActiveSupport::TimeWithZone then item.iso8601(6)
        else item.as_json
        end
      end
      Digest::SHA256.hexdigest(JSON.generate(canonical.call(value)))
    end

    def self.identity(uri)
      value = Webpages::PublisherUrl.canonical_identity(uri)
      parsed = URI.parse(value)
      raise ArgumentError, 'Invalid entity URI' unless parsed.is_a?(URI::HTTP) && parsed.host.present? && parsed.userinfo.nil?
      value
    rescue URI::InvalidURIError
      raise ArgumentError, 'Invalid entity URI'
    end

    def self.candidate!(uri, klass, website)
      local = Webpage.joins(:website).where(rdf_uri: Webpages::PublisherUrl.identity_variants(uri),
        rdfs_class_id: RdfsClass.where(name: klass).select(:id)).where('websites.test_copy_of_website_id IS NULL OR websites.id = ?', website.id).exists?
      external = uri.match?(%r{\Ahttps?://kg\.artsdata\.ca/resource/[A-Za-z0-9_.~-]+\z}) || uri.match?(%r{\Ahttps?://www\.wikidata\.org/entity/Q[1-9]\d*\z})
      raise ArgumentError, 'Candidate must be a known local entity or a reviewed supported provider URI' unless local || external
    end

    def self.parse(cache)
      return [] if cache.blank?
      values = JSON.parse(cache)
      values = [values] if values.is_a?(Array) && values.first.is_a?(String)
      raise Conflict, 'Malformed entity evidence requires separate review' unless values.is_a?(Array) && values.all? do |entry|
        entry.is_a?(Array) && entry.size >= 2 && entry.first.is_a?(String) && %w[Place Person Organization].include?(entry[1]) &&
          entry.drop(2).all? { |pair| pair.is_a?(Array) && pair.size == 2 && pair.all? { |part| part.is_a?(String) } }
      end
      values
    rescue JSON::ParserError
      raise Conflict, 'Malformed entity evidence requires separate review'
    end
    private_class_method :family, :state, :digest, :identity, :candidate!, :parse
  end
end
