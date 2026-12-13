require_relative 'health_fixtures'

module EventReviewFixtures
  include HealthFixtures

  def build_review_site
    build_health_site
    @page = health_event(1)
    @statement = @page.statements.find_by!(source: @sources.fetch(@date_property))
    @cache = review_capture(@page)
  end

  def review_capture(page, body: '<html><body><h1>Event</h1><p>1 May 2027 at 20:00</p></body></html>', status: 200)
    key = Distillator::WringerUrlKey.call(page.url)
    Distillator::FetchCache.create!(uri_key: key.uri_key, normalized_url: page.url, body: body, html: body,
      http_response_code: status, successful_refresh: Time.current, scrape_date: Time.current, final_url: page.url)
  end

  def review_assess(rows = [@statement], **overrides)
    defaults = { website: @site, statement_ids: rows.map(&:id),
      tokens: rows.to_h { |row| [row.id.to_s, EventReviews::Assess.token(EventReviews::Evidence.new(row))] },
      request_key: SecureRandom.uuid, verdict: 'faithful', reviewer: 'QA reviewer', note: 'The selected Dates reflect the captured performance schedule.',
      reference: 'Publisher schedule section, checked against the dated original', capture_assessment: 'consistent' }
    EventReviews::Assess.call(**defaults.merge(overrides))
  end
end
