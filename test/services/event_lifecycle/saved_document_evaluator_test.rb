require "test_helper"
require "socket"

class EventLifecycle::SavedDocumentEvaluatorTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Synthetic publisher", seedurl: "museum-evidence-org")
    klass = RdfsClass.find_or_create_by!(name: "Event")
    @property = Property.create!(rdfs_class: klass, label: "Dates", uri: "http://schema.org/startDate", value_datatype: "xsd:dateTime")
    @page = Webpage.new(website: @site, url: "https://example.org/exhibition", rdf_uri: "urn:museum:event", language: "en", rdfs_class: klass)
  end

  def evaluate(html:, date_dsl: "xpath=//time/@datetime;ruby=$array.map(&:strip)", marker_dsl: "css=.past-notice;ruby=$array.map(&:strip)")
    EventLifecycle::SavedDocumentEvaluator.call(html: html, url: @page.url, property: @property, webpage: @page,
      dates: EventLifecycle::SavedDocumentEvaluator.expand(date_dsl),
      marker: EventLifecycle::SavedDocumentEvaluator.expand(marker_dsl))
  end

  test "a different publisher works through YAML observations existing DSL and the generic classifier in both languages" do
    yaml = YAML.safe_load(File.read(EventLifecycle::Policy::PATH))
    yaml.fetch("websites")[@site.seedurl] = { "profile" => "publisher_marked_past", "inherit_qa" => true,
      "markers" => {
        "en" => { "dsl" => "css=.past-notice;ruby=$array.map(&:strip)", "equals" => ["Exhibition ended"] },
        "fr" => { "dsl" => "xpath=//aside/text();ruby=$array.map(&:strip)", "equals" => ["Exposition terminée"] }
      } }
    policy = EventLifecycle::Policy::Registry.new(YAML.dump(yaml)).for(@site)
    { "en" => "<div class='past-notice'> Exhibition ended </div>", "fr" => "<aside> Exposition terminée </aside>" }.each do |language, markup|
      html = "<html><time datetime='2026-11-01T20:00:00-05:00'></time>#{markup}</html>"
      extracted = evaluate(html: html, marker_dsl: policy.marker(language).fetch("dsl"))
      assert_equal ["2026-11-01T20:00:00-05:00"], extracted.fetch("dates")
      result = EventLifecycle::Classifier.call(policy: policy, language: language, status: "dated", dates: extracted.fetch("dates"),
        marker_values: extracted.fetch("marker_values"), today: Date.new(2026, 12, 7))
      assert_equal "exclude", result.decision
      assert_equal policy.digest, result.policy_digest
    end
  end

  test "Dates Ruby stays supported while an indirect fetch inside the real runner cannot reach a controlled server" do
    server = TCPServer.new("127.0.0.1", 0)
    algorithm = "ruby=Object.const_get('TCP'+'Socket').new('127.0.0.1',#{server.addr[1]}).write('unwanted fetch')"
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { evaluate(html: "<html></html>", date_dsl: algorithm) }
    assert_nil IO.select([server], nil, nil, 0)
    assert_raises(EventLifecycle::SavedDocumentEvaluator::Invalid) do
      EventLifecycle::SavedDocumentEvaluator.expand('url="https://example.org/other";xpath=//time')
    end
  ensure
    server&.close
  end

  test "successful empty Dates remain distinct from extraction failure" do
    assert_equal [], evaluate(html: "<html><aside>Old</aside></html>").fetch("dates")
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { evaluate(html: "<html></html>", date_dsl: "ruby=raise 'broken Dates'") }
  end
end
