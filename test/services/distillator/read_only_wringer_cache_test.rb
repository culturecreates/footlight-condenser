require "test_helper"
require "pg"

class Distillator::ReadOnlyWringerCacheTest < ActiveSupport::TestCase
  include WringerEvidenceFixtures
  self.fixture_table_names = []

  def environment
    wringer_evidence_environment
  end

  def provider(rows = [])
    wringer_evidence_provider(rows)
  end

  def key(kind = "normalized", value = "cached-key")
    Distillator::CachedDocumentResolver::Key.new(kind: kind, uri_key: value, normalized_url: "https://example.org/event")
  end

  test "real PostgreSQL lookup preserves cache values and reports exact key provenance" do
    reader = provider([["cached-key", "original saved HTML"]])
    found = reader.lookup(keys: [key])
    assert_equal "original saved HTML", found.fetch(:row).fetch("html")
    assert_equal "200", found.fetch(:row).fetch("http_response_code")
    assert_equal "2026-12-01 12:00:00", found.fetch(:row).fetch("successful_refresh")
    assert_equal "normalized", found.fetch(:key).kind
    assert_equal environment.fetch("CONDENSER_WRINGER_EVIDENCE_DATABASE"), found.fetch(:provenance).fetch(:provider_database)
  end

  test "the reader enforces read-only transactions even with a write-capable local role" do
    reader = provider
    assert_raises(PG::ReadOnlySqlTransaction) do
      reader.send(:with_connection, reader.send(:connection_options)) do |connection|
        connection.exec("UPDATE public.websites SET name = name WHERE false")
      end
    end
  end

  test "legacy-key lookup works and ambiguous or absent data cannot be silently chosen" do
    legacy = key("legacy", "legacy-key")
    found = provider([[legacy.uri_key, "legacy HTML"]]).lookup(keys: [key, legacy])
    assert_equal "legacy", found.fetch(:key).kind
    assert_nil provider.lookup(keys: [key])
    assert_raises(Distillator::ReadOnlyWringerCache::Unavailable) do
      provider([["cached-key", "first"], ["cached-key", "conflict"]]).lookup(keys: [key])
    end
  end

  test "disabled or incomplete configuration never connects to a default database" do
    connect = mock("must not connect")
    connect.expects(:call).never
    assert_nil Distillator::ReadOnlyWringerCache.new(environment: {}, connect: connect).lookup(keys: [key])
    bad = Distillator::ReadOnlyWringerCache.new(environment: { "CONDENSER_WRINGER_EVIDENCE_ENABLED" => "true" }, connect: connect)
    assert_raises(Distillator::ReadOnlyWringerCache::Unavailable) { bad.lookup(keys: [key]) }
    %w[PGHOSTADDR PGSERVICE PGSERVICEFILE].each do |variable|
      routed = Distillator::ReadOnlyWringerCache.new(environment: environment.merge(variable => "unexpected-routing"), connect: connect)
      assert_raises(Distillator::ReadOnlyWringerCache::Unavailable) { routed.lookup(keys: [key]) }
    end
  end
end
