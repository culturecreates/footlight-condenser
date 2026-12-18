# frozen_string_literal: true

require "test_helper"
require "digest"
require "uri"

# Exercise saved Event data -> actual export job/JSON-LD -> simulated transport
# -> actual callback endpoint -> shared Health, report and Monitoring evidence.
# No external publisher, S3, Artsdata, Aggregator or CMS requests.
class PublicationDeliveryContractTest < ActionDispatch::IntegrationTest
  ROOT_URL = "https://condenser.example"
  IMPORT_OK = "Artsdata import result: {:code=>204}"
  IMPORT_FAILED = "Artsdata import result: {:code=>422}"
  POST_IMPORT_OK = 'Artsdata post import SPARQLs result: {:code=>204, :msg=>"Successful SPARQLs: x. Failed SPARQLs: "}'
  DELIVERY_CODE = Health::DeliveryExpectation::CODE

  setup do
    @slot = Time.zone.local(2026, 12, 14, 23)
    @deadline = @slot + 2.hours
    @objects = {}
    @submissions = {}
    # Only the test may simulate a production-authorized environment. The
    # real job, cycle claim, payload generation and delivery methods still run.
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    Distillator::TransitionRuntime.stubs(:staging?).returns(false)
    ResourcesController.any_instance.stubs(:other_entities).returns([])
    client = mock("simulated S3 transport")
    Aws::S3::Client.expects(:new).times(4).returns(client)
    client.expects(:put_object).times(4).with do |**options|
      assert_equal "data.culturecreates.com", options.fetch(:bucket)
      assert_equal "*", options.fetch(:if_none_match)
      key = options.fetch(:key)
      refute @objects.key?(key), "An immutable S3 object was overwritten"
      @objects[key] = options.fetch(:body)
      true
    end.returns(:stored)
    HTTParty.expects(:post).twice.with do |url, **options|
      assert_equal ExportGraphToDatabus.artsdata_databus_api_url, url
      query = options.fetch(:query)
      version = query.fetch(:version)
      refute @submissions.key?(version), "Duplicate Databus submission"
      @submissions[version] = query
      true
    end.returns(stub(code: 201, parsed_response: {}))
  end

  test "one exact publication carries its payload and acknowledgements across operational views without confusing consecutive versions" do
    older = current = nil
    travel_to(@slot - 1.day + 5.minutes) do
      create_saved_events
      older = publish
      assert_payload(older, "Trace title one")
      assert_equal "unverified", export_evidence.dig(:stages, :import, :status)
      receipt(older, "DataID created: #{older.data_id}")
      receipt(older, "Passed SHACL")
      receipt(older, IMPORT_OK)
      receipt(older, POST_IMPORT_OK)
      assert_equal "acknowledged", expectation[:state]
    end

    travel_to(@slot + 5.minutes) do
      # A changed saved Statement produces a genuinely different graph.
      @title_statement.update_columns(cache: "Trace title two", cache_refreshed: Time.current)
      current = publish
      assert_payload(current, "Trace title two")
      refute_equal older.version, current.version
      refute_equal older.dataset_uri, current.dataset_uri
      refute_equal older.sha256, current.sha256
      assert_equal "awaiting", expectation[:state]
      assert_equal false, expectation[:latest_publication_import_acknowledged]
      assert_equal "unverified", export_evidence.dig(:stages, :import, :status)
      receipt(current, "DataID created: #{current.data_id}")
      receipt(current, "Passed SHACL")
      assert_equal "awaiting", expectation[:state]
    end

    travel_to(@deadline) do
      # Both valid old-version and legacy callbacks can arrive today. Neither
      # constitutes acceptance of today's version.
      receipt(older, IMPORT_OK)
      post webhook_messages_path(format: :json), params: { artifact: @site.seedurl, message: IMPORT_OK }
      assert_response :created
      assert_nil Message.where(artifact: @site.seedurl).order(:id).last.publication_id
      assert_equal "overdue", expectation[:state]
      assert_equal @deadline, expectation[:deadline]
      assert_equal current.dataset_uri, expectation.dig(:latest_publication, :dataset_uri)
      assert_equal false, expectation[:latest_publication_import_acknowledged]
      assert_equal "unverified", export_evidence.dig(:stages, :import, :status)
      assert_delivery_attention(true)
      assert_dashboard_attention(true)
      Monitoring::DeliveryAudit.call
      issue = delivery_issue
      assert_nil issue.resolved_at
      assert_equal "overdue", issue.evidence["state"]
    end

    travel_to(@deadline + 1.minute) do
      assert_no_difference("Message.count") do
        post_callback(current, "DataID created: #{older.data_id}")
        assert_response :unprocessable_entity
      end
      failed = receipt(current, IMPORT_FAILED)
      assert_equal failed.id, export_evidence.dig(:stages, :import, :message_id)
      assert_equal "danger", export_evidence[:status]
      assert_equal "overdue", expectation[:state]
      assert_nil delivery_issue.reload.resolved_at
      assert_equal failed.id, accounting.dig(:latest, "import_callback", :id)
      assert portfolio[:findings].any? { |finding| finding[:code] == "import_callback" && finding[:state] == "danger" }
    end

    accepted = nil
    travel_to(@deadline + 2.minutes) do
      accepted = receipt(current, IMPORT_OK)
      observed = expectation
      assert_equal "acknowledged", observed[:state]
      assert observed[:late]
      assert_equal current.dataset_uri, observed[:successful_import_dataset_uri]
      assert_equal accepted.id, observed[:last_successful_import_message_id]
      assert_equal true, observed[:latest_publication_import_acknowledged]
      assert_equal "unverified", export_evidence.dig(:stages, :post_import, :status)
      assert_delivery_attention(false)
      assert_dashboard_attention(false)
      Monitoring::DeliveryAudit.call
      assert_equal Time.current, delivery_issue.reload.resolved_at
      assert_equal "acknowledgement_received", delivery_issue.evidence["closure_reason"]
    end

    travel_to(@deadline + 3.minutes) do
      # A later old-version failure must not obscure the current success.
      receipt(current, POST_IMPORT_OK)
      receipt(older, IMPORT_FAILED)
      evidence = export_evidence
      assert_equal "good", evidence[:status]
      assert_equal current.dataset_uri, evidence.dig(:publication, :dataset_uri)
      assert_equal accepted.id, evidence.dig(:stages, :import, :message_id)
      assert_equal "publication_scoped_callbacks", evidence[:dataset_lineage]
      assert_equal "unverified_lineage", evidence[:evidence_relation]
      assert_equal accepted.id, accounting.dig(:latest, "import_callback", :id)
      assert_equal 2, accounting.dig(:outcomes, "import_callback:not_confirmed")
      assert_equal 4, accounting.dig(:outcomes, "import_callback:passed")
      assert_equal "acknowledged", expectation[:state]
      refute portfolio[:findings].any? { |finding| [DELIVERY_CODE, "import_callback"].include?(finding[:code]) }

      assert_no_difference(["Distillator::Publication.count", "Message.count", "MonitoringIssue.count"]) do
        get website_health_path(@site, tab: "artsdata")
        assert_response :success
        assert_select "#health-artsdata-report code", text: current.dataset_uri
        %w[shacl import post_import].each do |stage|
          assert_select "#health-artsdata-report [data-export-stage='#{stage}'].health-traffic--good"
        end
      end
    end

    assert_equal 2, Distillator::Publication.where(website: @site).count
    assert_equal 4, @objects.size
    assert_equal 2, @submissions.size
  end

  private

  def create_saved_events
    @site = Website.create!(name: "Publication QA trace", seedurl: "publication-qa-trace",
      default_language: "en", operational_status: "active", distillator_mode: "active", monitorable: true,
      schedule_every_days: 1, schedule_time: @slot.utc, last_refresh: @slot - 1.day,
      created_at: @slot - 10.days)
    @good, @bad = %w[good bad].map do |key|
      @site.webpages.create!(url: "https://fixtures.example/trace-#{key}", rdf_uri: "footlight:publication-qa-#{key}",
        language: "en", rdfs_class: rdfs_classes(:one), archive_date: 1.year.from_now)
    end
    title = source("Title", "http://schema.org/name", language: "en")
    dates = source("Dates", "http://schema.org/startDate", datatype: "xsd:dateTime")
    location = source("Location", "http://schema.org/location", datatype: "xsd:anyURI")
    @title_statement = save_value(@good, title, "Trace title one")
    save_value(@bad, title, "Excluded Event")
    [@good, @bad].each do |page|
      save_value(page, location, '[["Venue","Place",["Venue","http://kg.artsdata.ca/resource/K11-1"]]]')
    end
    save_value(@good, dates, '["2027-06-21T19:00:00-04:00"]')
    save_value(@bad, dates, "[]", manual: false, status: "missing")
  end

  def source(label, uri, language: "", datatype: nil)
    property = Property.create!(label: label, uri: uri, value_datatype: datatype, rdfs_class: @good.rdfs_class)
    @site.sources.create!(property: property, language: language, selected: true, algorithm_value: "manual=")
  end

  def save_value(page, source, value, manual: true, status: "updated")
    row = page.statements.create!(source: source, cache: value, selected_individual: true, status: "initial",
      status_origin: "condenser_refresh", manual: manual)
    row.update_columns(status: status, cache_refreshed: Time.current)
    row.reload
  end

  def publish
    @site.update!(last_refresh: Time.current)
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: ROOT_URL,
      status: "ready", queue_completed_at: Time.current)
    assert_equal [@good.rdf_uri], EventsController.new.publishable_events(@site.seedurl)
    # Duplicate delivery of this cycle must not generate a second publication.
    2.times { ExportToArtsdataJob.perform_now(@site.seedurl, ROOT_URL, cycle.id) }
    assert_equal "exported", cycle.reload.status
    Distillator::Publication.find_by!(refresh_cycle_id: cycle.id)
  end

  def assert_payload(publication, title)
    payload = @objects.fetch(URI(publication.download_url).path.delete_prefix("/"))
    manifest = JSON.parse(@objects.fetch(URI(publication.manifest_url).path.delete_prefix("/")))
    query = @submissions.fetch(publication.version)
    assert_equal publication.download_url, query.fetch(:downloadUrl)
    assert_equal publication.artifact, query.fetch(:artifact)
    assert_equal "footlight", query.fetch(:group)
    assert_equal "artsdata", query.fetch(:shacl)
    assert_equal publication.sha256, Digest::SHA256.hexdigest(payload)
    assert_equal publication.byte_size, payload.bytesize
    assert_equal publication.dataset_uri, manifest.fetch("dataset_uri")
    assert_equal publication.sha256, manifest.fetch("sha256")
    assert_equal [JsonldGenerator.full_uri(@good.rdf_uri)], manifest.fetch("emitted_event_rdf_ids")
    assert_includes payload, title
    refute_includes payload, "publication-qa-bad"
    refute_includes manifest.to_json, "publication-qa-bad"
    assert_equal [@bad.rdf_uri], publication.local_outcomes.fetch("ineligible_root_rdf_ids")
    assert_equal 1, publication.eligible_event_count
    assert_equal 1, publication.emitted_event_node_count
    assert publication.stored_at
    assert publication.manifest_stored_at
    assert publication.submission_accepted_at
    assert_nil publication.registration_confirmed_at
  end

  def post_callback(publication, body)
    # Send the actual generated callback URL (including its original token),
    # never a separately constructed or direct database receipt.
    uri = URI(@submissions.fetch(publication.version).fetch(:reportCallbackUrl))
    post uri.request_uri, params: { message: body }
  end

  def receipt(publication, body)
    assert_difference("Message.count", 1) do
      post_callback(publication, body)
      assert_response :created
    end
    publication.messages.order(:id).last.tap { |message| assert_equal body, message.message }
  end

  def expectation = Health::DeliveryExpectation.call(website: @site.reload)
  def export_evidence = Health::ArtsdataExportEvidence.call(website: @site.reload)
  def portfolio = Health::PortfolioOperations.call(websites: [@site.reload])
  def accounting = Health::ArtsdataAccounting.call(websites: [@site.reload])[:rows].sole
  def delivery_issue = MonitoringIssue.where(seedurl: @site.seedurl, kind: DELIVERY_CODE).sole

  def assert_delivery_attention(overdue)
    assessment = Health::Assessment.call(website: @site.reload)
    assert_equal overdue, assessment[:operational_issues].any? { |issue| issue[:code] == DELIVERY_CODE }
    map = Health::ActionMap.new(website: @site, assessment: assessment, routes: Rails.application.routes.url_helpers)
    artsdata = (map.nodes + map.overflow).find { |entry| entry[:id] == "artsdata" }
    assert_equal overdue ? "danger" : "good", artsdata.fetch(:state)
    assert_equal overdue, portfolio[:findings].any? { |issue| issue[:code] == DELIVERY_CODE }
    assert_equal overdue ? "overdue" : "acknowledged", accounting[:delivery_expectations].sole[:state]
  end

  def assert_dashboard_attention(overdue)
    assert_no_difference(["Distillator::Publication.count", "Message.count", "MonitoringIssue.count"]) do
      %w[action information].each do |view|
        get websites_path, params: { dashboard: view, q: @site.name }
        assert_response :success
        row = "tr[data-website-id='#{@site.id}']"
        assert_select row, count: 1
        assert_select "#{row} [data-delivery-expectation=overdue]", count: overdue ? 1 : 0
      end
    end
  end
end
