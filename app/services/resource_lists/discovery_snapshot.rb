# frozen_string_literal: true

module ResourceLists
  # Immutable hand-off between collection, optional future pre-treatment,
  # pairing and (separately authorized) import. These are proposals, never RDF
  # assignments. Exact repeated sightings merge provenance, not event identity.
  class DiscoverySnapshot
    Candidate = Data.define(:language, :discovered_url, :identity_url, :fetch_url,
      :proposed_rdf_uri, :context, :observations)
    attr_reader :candidates, :errors, :digest, :status

    # JSONB does not retain object key ordering. Canonicalize objects, while
    # retaining meaningful array/page/occurrence order, for replayable digests.
    def self.digest_for(payload)
      canonical = lambda do |value|
        case value
        when Hash then value.keys.sort.to_h { |key| [key, canonical.call(value.fetch(key))] }
        when Array then value.map { |item| canonical.call(item) }
        else value
        end
      end
      Digest::SHA256.hexdigest(JSON.generate(canonical.call(payload.except("digest"))))
    end

    def self.from_h(payload)
      raise ArgumentError, "Discovery snapshot digest mismatch" unless payload["digest"] == digest_for(payload)
      instance = allocate
      instance.instance_variable_set(:@payload, payload.deep_dup)
      instance.instance_variable_set(:@digest, payload.fetch("digest"))
      instance.instance_variable_set(:@status, payload.fetch("status"))
      instance.instance_variable_set(:@errors, payload.fetch("errors"))
      instance.instance_variable_set(:@candidates, payload.fetch("candidates").map { |item| Candidate.new(**item.symbolize_keys) })
      instance.freeze
    end

    def initialize(website_id:, configuration_digest:, pages:, proofs:, errors: [], prepared_source_manifest: nil)
      @website_id = website_id
      @configuration_digest = configuration_digest
      @pages, @proofs = pages.deep_dup, proofs.deep_dup
      @errors = errors.dup
      by_url = {}
      @pages.each do |page|
        next unless page[:status] == "passed"
        urls = page.dig(:results, "Webpage URL List", :values)
        keys = page.dig(:results, "URI List", :values)
        pairing_keys = page.dig(:results, "Pairing Key List", :values)
        next unless urls.is_a?(Array) && keys.is_a?(Array) && urls.size == keys.size &&
          (!pairing_keys || (pairing_keys.is_a?(Array) && urls.size == pairing_keys.size))
        urls.zip(keys).each_with_index do |(url, key), index|
          url_key = [page[:language], url]
          existing = by_url[url_key]
          if existing && existing[:proposed_rdf_uri] != key
            @errors << "conflicting_keys_for_url:#{page[:language]}:#{url}"
            next
          end
          # Repeated keys across distinct URLs are reconciliation ambiguities,
          # not a lost/partial collection. Preserve both for the existing table.
          entry = by_url[url_key] ||= { language: page[:language], discovered_url: url,
            identity_url: nil, fetch_url: url, proposed_rdf_uri: key, context: {}, observations: [] }
          if pairing_keys
            current_key = pairing_keys[index].to_s.strip
            previous_key = entry[:context]["pairing_key"]
            entry[:context]["pairing_key_conflict"] = true if entry[:context].key?("pairing_key") && previous_key != current_key
            entry[:context]["pairing_key"] = entry[:context]["pairing_key_conflict"] ? "" : current_key
          end
          entry[:observations] << { resource_list_webpage_id: page[:webpage_id],
            owner_website_id: page[:owner_website_id], page_url: page[:url],
            page_index: page[:capture_index], position: index + 1,
            position_basis: "url_list_output",
            source_id: page.dig(:results, "Webpage URL List", :source_id),
            uri_source_id: page.dig(:results, "URI List", :source_id),
            fetch: page[:fetch] }
        end
      end
      @candidates = by_url.values.map { |entry| Candidate.new(**entry) }
      @errors.uniq!
      @status = if @errors.any? || @proofs.empty? || @proofs.any? { |proof| proof[:status] == "incomplete" }
        "incomplete"
      elsif @candidates.empty?
        "no_event_discovery"
      elsif @proofs.all? { |proof| proof[:status].in?(%w[complete no_event_discovery]) }
        "complete_capture"
      else
        "incomplete"
      end
      @payload = JSON.parse(JSON.generate({ version: 1, website_id: @website_id,
        configuration_digest: @configuration_digest, status: @status, candidates: @candidates.map(&:to_h),
        pages: @pages, proofs: @proofs, errors: @errors, import_authorized: false }))
      @payload["prepared_source_manifest"] = prepared_source_manifest.deep_dup if prepared_source_manifest
      @digest = self.class.digest_for(@payload)
      @payload["digest"] = @digest
      deep_freeze(@payload)
      deep_freeze(@candidates)
      deep_freeze(@errors)
      freeze
    end

    def to_h = @payload.deep_dup

    private

    def deep_freeze(value)
      case value
      when Hash then value.each { |key, item| deep_freeze(key); deep_freeze(item) }
      when Array then value.each { |item| deep_freeze(item) }
      when Candidate then value.to_h.each_value { |item| deep_freeze(item) }
      end
      value.freeze
    end
  end
end
