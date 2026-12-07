require "test_helper"

class EventLifecycle::PolicyTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  Site = Data.define(:seedurl, :test_copy_of_website_id, :test_copy_of_website)

  def site(seedurl = "placedesarts-com", parent: nil)
    Site.new(seedurl: seedurl, test_copy_of_website_id: parent ? 123 : nil, test_copy_of_website: parent)
  end

  def document
    YAML.safe_load(File.read(EventLifecycle::Policy::PATH))
  end

  def registry(data = document)
    EventLifecycle::Policy::Registry.new(YAML.dump(data))
  end

  test "PdA policy has explicit reusable rules and stable immutable fingerprint" do
    configured = registry.for(site)
    assert_equal "publisher_marker", configured.configuration.fetch("mode")
    assert_equal "allow_with_marker", configured.configuration.fetch("undated")
    assert_equal 21, configured.configuration.fetch("max_evidence_age_days")
    assert_equal ["evenement_passe"], configured.marker("fr").fetch("equals")
    assert_equal ["past_event"], configured.marker("en").fetch("equals")
    assert_equal configured.digest, registry(document.to_a.reverse.to_h).for(site).digest
    assert_raises(FrozenError) { configured.marker("en").fetch("equals") << "changed" }
    assert_raises(FrozenError) { configured.digest.replace("changed") }
    changed = document
    changed.fetch("profiles").fetch("publisher_marked_past")["max_evidence_age_days"] = 90
    refute_equal configured.digest, registry(changed).for(site).digest
    changed = document
    changed.fetch("websites").fetch("placedesarts-com").fetch("markers").fetch("en")["dsl"] = "css=.archive"
    refute_equal configured.digest, registry(changed).for(site).digest
  end

  test "QA inheritance is explicit and cannot be inferred from a similar seedurl" do
    parent = site
    copy = site("unrelated-qa-name", parent: parent)
    assert registry.for(copy).inherited
    assert_equal registry.for(parent).digest, registry.for(copy).digest
    assert_raises(EventLifecycle::Policy::NotConfigured) { registry.for(site("placedesartstest-com")) }
    disabled = document
    disabled.fetch("websites").fetch("placedesarts-com")["inherit_qa"] = false
    assert_raises(EventLifecycle::Policy::NotConfigured) { registry(disabled).for(copy) }
    assert_raises(EventLifecycle::Policy::Invalid) { registry.for(site("nested-qa", parent: copy)) }
  end

  test "another publisher and single or multiple languages need only YAML and DSL" do
    config = document
    config.fetch("websites")["example-museum-org"] = {
      "profile" => "publisher_marked_past", "inherit_qa" => false,
      "markers" => { "en" => { "dsl" => "css=.past-notice;ruby=$array.map(&:strip)", "equals" => ["Exhibition has ended"] } }
    }
    en = registry(config).for(site("example-museum-org"))
    assert_equal ["Exhibition has ended"], en.marker("en").fetch("equals")
    assert_raises(EventLifecycle::Policy::Invalid) { en.marker("fr") }
    config.fetch("websites").fetch("example-museum-org").fetch("markers")["fr"] = {
      "dsl" => "xpath=//aside[@class='termine']/text()", "equals" => ["Exposition terminée"] }
    bilingual = registry(config).for(site("example-museum-org"))
    assert_equal %w[en fr], bilingual.markers.keys.sort
    assert_equal en.configuration, bilingual.configuration
  end

  test "Dates-only exclusion requires an explicit named profile and never allows empty Dates" do
    config = document
    config.fetch("profiles")["verified_dates_only"] = {
      "mode" => "past_dates", "undated" => "hold", "recovery" => "policy_archives_only" }
    config.fetch("websites")["dates-only-org"] = { "profile" => "verified_dates_only", "inherit_qa" => false, "markers" => {} }
    assert_equal "past_dates", registry(config).for(site("dates-only-org")).configuration.fetch("mode")
    config.fetch("profiles").fetch("verified_dates_only")["undated"] = "allow_with_marker"
    assert_raises(EventLifecycle::Policy::Invalid) { registry(config) }
  end

  test "policy changes invalidate historical captures without changing discovery identity for disabled sites" do
    website = Website.create!(name: "Policy fingerprint", seedurl: "policy-fingerprint")
    baseline = ResourceLists::DiscoveryConfiguration.digest(website)
    EventLifecycle::Policy.stubs(:identity_for).returns(["configured", "first-policy"])
    assert_equal baseline, ResourceLists::DiscoveryConfiguration.digest(website)
    # An incomplete Website must still have a configuration identity so normal
    # acquisition can fail closed per candidate instead of losing all progress.
    website.update_columns(exclude_past_events: true)
    first = ResourceLists::DiscoveryConfiguration.digest(website)
    EventLifecycle::Policy.stubs(:identity_for).returns(["configured", "changed-policy"])
    refute_equal first, ResourceLists::DiscoveryConfiguration.digest(website)
    website.update_columns(exclude_past_events: false)
    assert_equal baseline, ResourceLists::DiscoveryConfiguration.digest(website)
  end

  test "malformed unsafe ambiguous or unreviewed policies fail closed" do
    invalid = ["", "schema_version: 1\nschema_version: 1\n", "--- !ruby/object:Object {}",
      "defaults: &x {}\nprofiles: *x", YAML.dump(document) + "---\nignored: true\n"]
    invalid.each { |yaml| assert_raises(EventLifecycle::Policy::Invalid) { EventLifecycle::Policy::Registry.new(yaml) } }
    [
      ->(data) { data["schema_version"] = 2 },
      ->(data) { data["unknown"] = true },
      ->(data) { data.fetch("defaults")["max_evidence_age_days"] = 0 },
      ->(data) { data.fetch("defaults")["batch_size"] = 51 },
      ->(data) { data.fetch("defaults")["max_evidence_age_days"] = "21" },
      ->(data) { data.fetch("profiles").fetch("publisher_marked_past")["recovery"] = "all_archives" },
      ->(data) { data.fetch("websites").fetch("placedesarts-com")["profile"] = "missing" },
      ->(data) { data.fetch("websites").fetch("placedesarts-com")["inherit_qa"] = "yes" },
      ->(data) { data.fetch("websites").fetch("placedesarts-com")["markers"] = {} },
      ->(data) { data.fetch("websites").fetch("placedesarts-com").fetch("markers").fetch("en")["equals"] = [] }
    ].each do |mutation|
      data = document
      mutation.call(data)
      assert_raises(EventLifecycle::Policy::Invalid) { registry(data) }
    end
    assert_raises(EventLifecycle::Policy::Invalid) { EventLifecycle::Policy::Registry.new("x" * (EventLifecycle::Policy::MAX_BYTES + 1)) }
    assert_raises(EventLifecycle::Policy::Invalid) { EventLifecycle::Policy.for(site, path: Rails.root.join("config/event_lifecycle/missing.yml")) }
  end
end
