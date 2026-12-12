# frozen_string_literal: true

module EventReviews
  # Read-only resolution of the documents recorded for the retained value. Never
  # follows links, evaluates URL expressions, scans caches or uses attempt-only
  # provenance to explain a last-good value. Receipts do not bind DSL steps.
  class DocumentChain
    LIMIT = Statements::FetchProvenance::MAX_DEPENDENCIES
    attr_reader :entries, :warnings

    def initialize(statement)
      @statement = statement
      @site = statement.webpage.website
      @warnings = []
      all = statement.fetch_provenance.to_h.deep_stringify_keys
      @proof = all.key?('saved') ? (all['saved'].is_a?(Hash) ? all['saved'] : {}) : all.except('attempt')
      @entries = []
      unless @proof['primary'].is_a?(Hash) && @proof.dig('primary', 'identity') == Digest::SHA256.hexdigest(statement.webpage.url)
        warnings << 'INCONCLUSIVE: no retained-value document chain is recorded for this Event URL.'
        return
      end
      dependencies = @proof['dependencies']
      unless dependencies.is_a?(Array)
        warnings << 'INCONCLUSIVE: additional document inventory is unavailable.'
        return
      end
      warnings << 'Additional inputs are incomplete; document order does not establish an execution-step binding.' if @proof['dependencies_incomplete'] || dependencies.size > LIMIT
      @entries = dependencies.first(LIMIT).each_with_index.map { |receipt, index| resolve(receipt, index) }
    end

    def snapshot
      { warnings: warnings, documents: entries.map { |entry| entry.except(:document) } }
    end

    private

    def resolve(receipt, index)
      base = { index: index, state: 'unavailable', receipt: receipt, reason: 'INCONCLUSIVE: the recorded input is not available as an authenticated local capture.' }
      return base unless receipt.is_a?(Hash) && receipt['identity'].to_s.match?(/\A[0-9a-f]{64}\z/) &&
        receipt['fingerprint'].to_s.match?(/\A[0-9a-f]{64}\z/) && receipt['cache_id'].to_s.match?(/\A[1-9][0-9]{0,18}\z/)
      cache = Distillator::FetchCache.find_by(id: receipt['cache_id'])
      return base unless cache && Digest::SHA256.hexdigest(cache.normalized_url.to_s) == receipt['identity']
      # A provider's cache id is not globally unique. Verify URL, body, and
      # Website cache namespace independently; never expose another QA copy.
      keys = [:call, :legacy].map { |method| Distillator::WringerUrlKey.public_send(method, cache.normalized_url) }.map(&:uri_key).uniq
      allowed = keys.dup
      allowed.concat(keys.map { |key| Distillator::QaFetchIsolation.cache_key(uri_key: key, website_id: @site.id) }) if @site.test_copy_of_website_id.present?
      return base unless allowed.include?(cache.uri_key)
      document = Distillator::CachedDocumentResolver.call(website: @site, url: cache.normalized_url, wringer: nil, local_only: true)
      return base unless document && document.fingerprint == receipt['fingerprint'] && document.content.is_a?(String) &&
        document.content.present? && document.content.bytesize <= Evidence::MAX_BYTES
      base.merge(state: 'recorded_capture', document: document, url: cache.normalized_url,
        fingerprint: document.fingerprint, cache_id: document.id, provenance: document.provenance,
        http_status: document.http_response_code, observed_at: document.successful_refresh&.iso8601(6),
        last_attempt_at: document.scrape_date&.iso8601(6), final_url: document.final_url,
        reason: 'Recorded retained-value input fingerprint matches. Visible matches corroborate saved values; the receipt does not bind selectors to execution steps.')
    rescue Distillator::CachedDocumentResolver::Unavailable, URI::InvalidURIError, Addressable::URI::InvalidURIError
      base
    end
  end
end
