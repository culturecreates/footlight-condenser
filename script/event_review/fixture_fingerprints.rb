module EventReviewFixtureFingerprints
  def self.call(site)
    pages = site.webpages.order(:id)
    urls = pages.select { |page| page.url.to_s.match?(%r{\Ahttps?://}) }.map { |page| Distillator::WringerUrlKey.call(page.url).uri_key }
    { statements: Statement.where(webpage_id: pages.select(:id)).order(:id), webpages: pages,
      sources: site.sources.order(:id), caches: Distillator::FetchCache.where(uri_key: urls).order(:id) }.transform_values do |scope|
      Digest::SHA256.hexdigest(JSON.generate(scope.map(&:attributes).as_json))
    end
  end
end
