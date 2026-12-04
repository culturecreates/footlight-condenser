# Opt-in audit probes. Existing tests remain intact; the ordinary 3,452-test
# denominator does not silently acquire these proposed regression cases.
require_relative "../services/resource_lists/coordinated_refresh_test"

class HierarchicalOwnershipProbe < ResourceLists::CoordinatedRefreshTest
  # Reuse the existing workflow's setup/helpers without rerunning inherited
  # scenarios as newly maintained tests under another class name.
  def self.runnable_methods = super.grep(/\Atest_hierarchy_/)

  def established_pair
    %w[fr en].map do |language|
      @website.webpages.create!(url: event_url(language, "a"), language: language,
        rdf_uri: "urn:existing:stable", rdfs_class: @event_class)
    end
  end

  test "hierarchy direct locked resolver independently rejects two established owners" do
    fr, en = established_pair
    en.update!(rdf_uri: "urn:existing:other")
    before = @website.webpages.order(:id).pluck(:id, :rdf_uri)
    result = nil
    assert_no_difference ["Webpage.count", "Statement.count"] do
      result = ResourceLists::ReviewedImportManifest.resolve_identity(website: @website, lock: true,
        candidates: [{ url: fr.url, language: "fr", key: "urn:proposal" }, { url: en.url, language: "en", key: "urn:proposal" }])
    end
    assert_includes result[:blockers], "Existing EN/FR RDF identities conflict"
    assert_equal before, @website.webpages.order(:id).pluck(:id, :rdf_uri)
  end

  test "hierarchy late owner change aborts the real importer before selected lists publish" do
    fr, en = established_pair
    capture(fr: ["a"], en: ["a"])
    probe(good_dates.select { |(_language, key), _dates| key == "a" })
    before = Statement.order(:id).pluck(:id, :cache, :selected_individual, :manual)
    worker = ResourceLists::CoordinatedRefresh.new(website: @website, probe: @probe, scheduled_at: nil)
    late_id = en.id
    worker.singleton_class.prepend(Module.new do
      define_method(:import_group) do |group|
        # Deterministic interleaving after correspondence vetting and before
        # locked identity resolution, using real records and transaction rollback.
        Webpage.find(late_id).update_columns(rdf_uri: "urn:existing:late-change")
        super(group)
      end
    end)
    error = assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { worker.call }
    assert_includes error.message, "Existing EN/FR RDF identities conflict"
    assert_equal "urn:existing:stable", fr.reload.rdf_uri
    assert_equal "urn:existing:stable", en.reload.rdf_uri
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :selected_individual, :manual)
  end
end
