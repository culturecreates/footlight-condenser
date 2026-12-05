require "test_helper"

class ResourceLists::DiscoverySnapshotTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def page(urls, keys, index: 1, language: "en")
    { webpage_id: 1, owner_website_id: 2, language: language, capture_index: index,
      url: "https://example.org/events?page=#{index}", status: "passed", fetch: { fingerprint: "a" * 64 },
      results: { "Webpage URL List" => { source_id: 3, values: urls }, "URI List" => { source_id: 4, values: keys } } }
  end

  def snapshot(pages, proofs: [{ status: "complete" }], errors: [])
    ResourceLists::DiscoverySnapshot.new(website_id: 2, configuration_digest: "b" * 64,
      pages: pages, proofs: proofs, errors: errors)
  end

  test "overlap merges provenance while conflicting per-language mappings block the snapshot" do
    url = "https://example.org/event?performance=1"
    merged = snapshot([page([url], ["urn:a"]), page([url], ["urn:a"], index: 2)])
    assert_equal "complete_capture", merged.status
    assert_equal 1, merged.candidates.size
    assert_equal [1, 2], merged.candidates.first.observations.map { |row| row[:page_index] }

    conflict = snapshot([page([url], ["urn:a"]), page([url], ["urn:b"], index: 2)])
    assert_equal "incomplete", conflict.status
    assert conflict.errors.any? { |error| error.include?("conflicting_keys_for_url") }
    collision = snapshot([page([url, "https://example.org/other"], %w[urn:a urn:a])])
    assert_equal "complete_capture", collision.status
    assert_equal 2, collision.candidates.size
    review = ResourceLists::KeyedCalendarReview.call(streams: { "en" => collision.candidates.map { |item| { url: item.discovered_url, key: item.proposed_rdf_uri } }, "fr" => [{ url: "https://example.org/fr/event", key: "urn:a" }] })
    assert_equal "ambiguous", review.groups.first.status
    assert_empty review.candidates
  end

  test "language variants and meaningful query values remain distinct candidates" do
    pages = [page(["https://example.org/event?performance=1", "https://example.org/event?performance=2"], %w[urn:a urn:b]),
      page(["https://example.org/fr/evenement?performance=1"], ["urn:a"], language: "fr")]
    data = snapshot(pages)
    assert_equal "complete_capture", data.status
    assert_equal 3, data.candidates.size
    assert data.candidates.all? { |row| row.context == {} && row.identity_url.nil? }
    assert_equal false, data.to_h.fetch("import_authorized")
  end

  test "failure does not discard the observations already collected or change previous snapshots" do
    pages = [page(["https://example.org/event"], ["urn:a"])]
    complete = snapshot(pages)
    failed = snapshot(pages, errors: ["fetch_failed"])
    assert_equal "incomplete", failed.status
    assert_equal 1, failed.candidates.size
    assert_equal "complete_capture", complete.status
    assert_not_equal complete.digest, failed.digest
  end

  test "digest survives JSON object reordering but retains occurrence order" do
    first = snapshot([page(%w[https://example.org/a https://example.org/b], %w[urn:a urn:b])])
    payload = first.to_h
    reorder = lambda do |value|
      case value
      when Hash then value.to_a.reverse.to_h.transform_values { |item| reorder.call(item) }
      when Array then value.map { |item| reorder.call(item) }
      else value
      end
    end
    assert_equal first.digest, ResourceLists::DiscoverySnapshot.digest_for(reorder.call(payload))
    payload["candidates"].reverse!
    assert_not_equal first.digest, ResourceLists::DiscoverySnapshot.digest_for(payload)
  end
end
