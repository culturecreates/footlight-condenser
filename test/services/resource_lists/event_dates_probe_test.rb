require "test_helper"

class ResourceLists::EventDatesProbeTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "Probe calendar", seedurl: "probe-calendar", default_language: "fr",
      graph_name: "https://example.org/probe", distillator_mode: "shadow")
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
    @property = Property.create!(label: "Dates", uri: "http://schema.org/startDate", rdfs_class: @event_class,
      value_datatype: "xsd:dateTime")
    @source = @website.sources.create!(property: @property, selected: true, language: "fr",
      algorithm_value: "xpath=//time/@datetime")
    @candidate = ResourceLists::DiscoverySnapshot::Candidate.new(language: "fr",
      discovered_url: "https://example.org/fr/event", fetch_url: "https://example.org/fr/event",
      identity_url: nil, proposed_rdf_uri: "footlight:probe-calendar_event", context: {}, observations: [])
  end

  def fetch(body, status: :ok, http_code: 200)
    Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:mode].nil? && args[:website_id] == @website.id }.returns(
      { status: status, http_code: http_code, body: body, raw_body: body, final_url: @candidate.fetch_url,
        headers: { content_type: "text/html" }, redirect_chain: [], fetch_path: "native", duration_ms: 1,
        wringer: { signals: { network_status: "ok", content_type: "html" }, hints: [] } })
  end

  def probe
    ResourceLists::EventDatesProbe.call(website: @website, candidate: @candidate)
  end

  test "successful empty Dates has fetch and source evidence without creating an Event or Statement" do
    fetch("<html><h1>Old event</h1></html>")
    result = nil
    assert_no_difference ["Webpage.count", "Statement.count"] do
      result = probe
    end
    assert_equal "undated", result.status
    assert_empty result.dates
    assert_equal @source.id, result.evidence.fetch(:source_id)
    assert_equal 200, result.evidence.dig(:fetch, :http_status)
  end

  test "dates are normalized through the ordinary datatype formatter" do
    fetch('<html><time datetime="2026-12-25T20:00:00-05:00"/></html>')
    result = probe
    assert_equal "dated", result.status
    assert_equal ["2026-12-25T20:00:00-05:00"], result.dates
  end

  test "fetch failure cannot become an undated-page exclusion" do
    fetch("<html>Temporary problem</html>", status: :abort, http_code: 503)
    assert_raises(ArgumentError) { probe }
  end

  test "publisher rate limiting stops independent probing instead of creating empty Dates" do
    fetch("<html>Too many requests</html>", status: :abort, http_code: 429)
    assert_raises(ResourceLists::EventDatesProbe::Blocked) { probe }
  end

  test "malformed Dates cannot become an exclusion" do
    fetch('<html><time datetime="someday"/></html>')
    assert_raises(ArgumentError) { probe }
  end

  test "manual and ambiguous sources are refused before fetching" do
    @source.update!(algorithm_value: "manual=")
    Distillator::FetchService.expects(:fetch_result).never
    assert_raises(ResourceLists::DiagnosticExtraction::Invalid) { probe }
  end

  test "PdA explicit past-event status is independent evidence; no Dates alone is not" do
    @website.update!(seedurl: "placedesarts-com")
    fetch('<html><div class="info__wrapper"><span data-tag="evenement_passe">Événement passé</span></div></html>')
    result = probe
    assert_equal "undated", result.status
    assert_equal "site_past_event_marker", result.evidence.dig(:past_event, :kind)
  end

  test "PdA English past status uses its own localized machine tag" do
    @website.update!(seedurl: "placedesarts-com")
    @source.update!(language: "")
    @candidate = @candidate.with(language: "en", discovered_url: "https://example.org/en/event", fetch_url: "https://example.org/en/event")
    fetch('<html><div class="info__wrapper"><span data-tag="past_event">Past event</span></div></html>')
    result = probe
    assert_equal "undated", result.status
    assert_equal "data-tag=past_event", result.evidence.dig(:past_event, :marker)
  end
  test "a Dates DSL may fetch its own JSON endpoint without an unused HTML request" do
    @source.update!(algorithm_value: 'json_url="https://example.org/api/event";json=$json["dates"];ruby=$array.flatten')
    body = JSON.generate(dates: ["2027-03-01T20:00:00-05:00"])
    Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == "https://example.org/api/event" }.returns(
      { status: :ok, http_code: 200, body: body, raw_body: body, final_url: "https://example.org/api/event", headers: {}, redirect_chain: [], wringer: {} })
    result = probe
    assert_equal "dated", result.status
    assert_equal ["2027-03-01T20:00:00-05:00"], result.dates
    refute result.evidence.key?(:language_links)
    refute result.evidence.key?(:past_event)
  end

  test "paced Dates obey a rate limit from a nested DSL endpoint instead of becoming empty Dates" do
    @source.update!(algorithm_value: 'json_url="https://example.org/api/event";json=$json["dates"]')
    Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == "https://example.org/api/event" }.returns(
      { status: :abort, http_code: 429, body: "Too many requests", raw_body: "Too many requests", final_url: "https://example.org/api/event",
        headers: { "Retry-After" => "60" }, redirect_chain: [], wringer: {} })
    pacer = ResourceLists::QaFetchPacer.new(min_interval: 1, sleeper: ->(_) {})
    assert_raises(ResourceLists::QaFetchPacer::Stopped) do
      ResourceLists::EventDatesProbe.call(website: @website, candidate: @candidate, qa_pacer: pacer)
    end
    assert_equal "rate_limited", pacer.halt_reason
    assert_equal 1, pacer.request_count
    assert_empty @website.webpages.event_pages
  end

end
