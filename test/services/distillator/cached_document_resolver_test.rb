require "test_helper"

class Distillator::CachedDocumentResolverTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Saved evidence", seedurl: "placedesarts-com")
    @url = "https://example.org/event"
    @wringer = mock("Wringer HTTP evidence fallback")
  end

  def native(status: 200)
    Struct.new(:id, :body, :html, :successful_refresh, :scrape_date, :http_response_code, :final_url).new(
      12, "native body", "native HTML", 1.day.ago, 1.day.ago, status, @url)
  end

  def wringer_row(key)
    { "id" => "77", "uri" => key.uri_key, "html" => "saved publisher HTML", "http_response_code" => "200",
      "scrape_date" => "2026-12-01 12:00:00.123456", "successful_refresh" => "2026-12-01 12:00:00.123456" }
  end

  def resolve(site: @site, url: @url)
    Distillator::CachedDocumentResolver.call(website: site, url: url, wringer: @wringer)
  end

  test "Distillator remains authoritative and cache lookup never populates a provider" do
    key = Distillator::WringerUrlKey.call(@url).uri_key
    Distillator::FetchCache.expects(:find_by).with(uri_key: key).returns(native(status: 404))
    Distillator::FetchCache.expects(:create!).never
    @wringer.expects(:enabled?).never
    doc = resolve
    assert_equal 404, doc.http_response_code
    assert_equal "distillator", doc.provenance[:provider]
    assert_equal "native body", doc.body
    assert_equal Digest::SHA256.hexdigest("native HTML"), doc.fingerprint
    assert_equal @url, doc.provenance[:original_url]
  end

  test "a miss resolves authentic Wringer fields without inventing final URL or cache records" do
    Distillator::FetchCache.stubs(:find_by).returns(nil)
    @wringer.expects(:enabled?).returns(true)
    @wringer.expects(:lookup).with do |keys:, max_age_days:|
      key = keys.first
      max_age_days == 21 && key.kind == "normalized" && key.uri_key == Distillator::WringerUrlKey.call(@url).uri_key
    end.returns({ row: wringer_row(Distillator::CachedDocumentResolver::Key.new(kind: "normalized",
      uri_key: Distillator::WringerUrlKey.call(@url).uri_key, normalized_url: @url)),
      key: Distillator::CachedDocumentResolver::Key.new(kind: "normalized", uri_key: "unused", normalized_url: @url),
      provenance: { service: "wringer_http", fetched_by_wringer: false } })
    assert_no_difference ["Distillator::FetchCache.count", "Webpage.count", "Statement.count"] do
      doc = resolve
      assert_equal "saved publisher HTML", doc.html
      assert_equal Digest::SHA256.hexdigest("saved publisher HTML"), doc.fingerprint
      assert_equal 200, doc.http_response_code
      assert_equal Time.utc(2026, 12, 1, 12, 0, 0, 123456), doc.successful_refresh
      assert_equal 77, doc.provenance[:provider_record_id]
      assert_equal "wringer", doc.provenance[:provider]
      refute doc.provenance[:read_only]
      assert_nil doc.final_url
      assert_nil doc.body
    end
  end

  test "an encoded ligature uses only the explicit legacy key when needed" do
    url = "https://example.org/c%C5%93ur"
    Distillator::FetchCache.stubs(:find_by).returns(nil)
    legacy = Distillator::CachedDocumentResolver::Key.new(kind: "legacy",
      uri_key: Distillator::WringerUrlKey.legacy(url).uri_key, normalized_url: Distillator::WringerUrlKey.legacy(url).normalized_url)
    @wringer.expects(:enabled?).returns(true)
    @wringer.expects(:lookup).with do |keys:, max_age_days:|
      max_age_days == 21 && keys.map(&:kind) == %w[normalized legacy] && keys.last.uri_key == legacy.uri_key && keys.first.uri_key != legacy.uri_key
    end.returns({ row: wringer_row(legacy), key: legacy, provenance: {} })
    result = resolve(url: url)
    assert_equal legacy.uri_key, result.uri_key
    assert_equal "legacy", result.provenance[:lookup_key_kind]
    assert_equal url, result.provenance[:original_url]
  end

  test "a QA-private record cannot be bypassed by shared or Wringer evidence" do
    copy = Website.create!(name: "QA evidence", seedurl: "saved-evidence-qa", test_copy_of_website: @site)
    key = Distillator::WringerUrlKey.call(@url).uri_key
    private_key = Distillator::QaFetchIsolation.cache_key(uri_key: key, website_id: copy.id)
    Distillator::FetchCache.expects(:find_by).with(uri_key: private_key).returns(native(status: 503))
    @wringer.expects(:enabled?).never
    result = resolve(site: copy)
    assert_equal "qa_private", result.provenance[:namespace]
    assert_equal private_key, result.provenance[:provider_uri]
    assert_equal 503, result.http_response_code
  end

  test "explicit local-only miss never checks or invokes Wringer fallback" do
    Distillator::FetchCache.stubs(:find_by).returns(nil)
    @wringer.expects(:enabled?).never
    @wringer.expects(:lookup).never
    assert_nil Distillator::CachedDocumentResolver.call(website: @site, url: @url, wringer: @wringer, local_only: true)
  end

  test "missing configured Wringer HTTP fallback leaves cache misses unavailable" do
    Distillator::FetchCache.stubs(:find_by).returns(nil)
    Distillator::FetchService.expects(:fetch_result).never
    @wringer.expects(:enabled?).returns(false)
    @wringer.expects(:lookup).never
    assert_nil resolve
  end
end
