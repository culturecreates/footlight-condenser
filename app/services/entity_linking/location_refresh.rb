module EntityLinking
  # Bounded explicit operator refresh, delegating extraction and reconciliation
  # to the existing helper. Never merges identities or chooses an ambiguous winner.
  class LocationRefresh
    def self.call(website:, statement_ids:, versions:, request_key:, helper: ApplicationController.helpers)
      ids = Array(statement_ids).map { |id| Integer(id.to_s, 10) }.uniq
      raise ArgumentError unless ids.size.between?(1, 50) && versions.is_a?(Hash) && GooglePlaces::TOKEN.match?(request_key.to_s)
      current = Health::Evidence.new(website: website).current_resolved.values.flatten.map(&:id)
      ids.map do |id|
        hex = Digest::SHA256.hexdigest("#{request_key}:#{id}")[0,32]
        key = "#{hex[0,8]}-#{hex[8,4]}-5#{hex[13,3]}-8#{hex[17,3]}-#{hex[20,12]}"
        version = versions.fetch(id.to_s, '')
        input = Digest::SHA256.hexdigest([website.id, id, version].to_json)
        EntityReviewOperation.transaction(requires_new: true) do
          website.lock!
          previous = EntityReviewOperation.find_by(request_key: key)
          if previous
            raise LinkEdit::Conflict, 'Refresh retry changed its evidence' unless previous.input_digest == input && previous.kind == 'location_refresh'
            next previous.details.fetch('result').symbolize_keys
          end
          row = Statement.includes(:webpage, source: :property).find(id)
          row.webpage.lock!; row.lock!; row.source.lock!
          LinkEdit.eligible!(row, website)
          raise LinkEdit::Conflict, 'Only current Event Location Statements are eligible' unless row.source.property.label == 'Location' && current.include?(row.webpage_id)
          receipt = EntityReviewOperation.create!(request_key: key, website: website, statement: row, kind: 'location_refresh', input_digest: input, resource_uri: row.webpage.rdf_uri)
          before = row.attributes.slice(*LinkEdit::STATE)
          result = { statement_id: id, status: 'held' }
          if row.manual?
            result[:status] = 'protected'
          elsif LinkEdit.version(row) != version
            result[:status] = 'stale'
          else
            names = JsonUriWrapper.build_json_from_anyURI(row.cache).reject { |entry| entry[:search].in?(['Manually added', 'Manually deleted']) }.map { |entry| entry[:search] }.compact_blank.uniq
            candidates = names.one? && names.first.length.between?(2, 200) ? Search.call(provider: 'Footlight', entity_class: 'Place', query: names.first, artsdata_url: '') : nil
            exact = candidates && candidates[:candidates].select { |candidate| candidate[:matched_names].any? { |name| name.casecmp?(names.first) } }
            if candidates && candidates[:status] == 'completed' && !candidates[:truncated] && exact.size <= 1
              begin
                outcome = helper.refresh_statement_helper(row)
                links = JsonUriWrapper.extract_uris_from_cache(row.reload.cache).map { |uri| Webpages::PublisherUrl.canonical_identity(uri) }.uniq
                if outcome[:saved] && links.many?
                  row.update_columns(before.merge('updated_at' => Time.current))
                  result[:status] = 'held_ambiguous'
                else
                  result[:status] = outcome[:saved] && Array(outcome[:errors]).empty? ? 'refreshed' : 'failed'
                end
              rescue Distillator::Pacing::Deferred => error
                result.merge!(status: 'deferred', retry_at: error.retry_at&.iso8601)
              rescue StandardError => error
                row.reload
                row.update_columns(before.merge('updated_at' => Time.current)) if row.cache != before['cache']
                result.merge!(status: 'failed', error_class: error.class.name)
              end
            else
              result[:status] = 'held_ambiguous_or_unknown'
            end
          end
          receipt.update!(details: { result: result })
          result
        end
      rescue LinkEdit::Conflict, ActiveRecord::RecordNotFound, ArgumentError, TypeError, NoMethodError => error
        { statement_id: id, status: 'held', error_class: error.class.name }
      end
    end
  end
end
