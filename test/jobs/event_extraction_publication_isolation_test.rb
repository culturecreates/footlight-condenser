require "test_helper"

class EventExtractionPublicationIsolationTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Event publication isolation", seedurl: "event-publication-isolation",
      default_language: "en", operational_status: "active")
    @good = page("good")
    @bad = page("bad")
    @title = source("Title", "http://schema.org/name", language: "en")
    @dates = source("Dates", "http://schema.org/startDate", datatype: "xsd:dateTime")
    @location = source("Location", "http://schema.org/location", datatype: "xsd:anyURI")
    [@good, @bad].each do |page|
      save_value(page, @title, "Event #{page.id}", manual: true)
      save_value(page, @location, '[["Venue","Place",["Venue","http://kg.artsdata.ca/resource/K11-1"]]]', manual: true)
    end
    save_value(@good, @dates, '["2027-06-21T19:00:00-04:00"]', manual: true)
    @bad_date = save_value(@bad, @dates, "[]", status: "missing")
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "running", queue_completed_at: Time.current)
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  def page(key)
    @site.webpages.create!(url: "https://fixtures.example/event-#{key}", rdf_uri: "footlight:publication-isolation-#{key}",
      language: "en", rdfs_class: rdfs_classes(:one), archive_date: 1.year.from_now)
  end

  def source(label, uri, language: "", datatype: nil)
    property = Property.create!(label: label, uri: uri, value_datatype: datatype, rdfs_class: @good.rdfs_class)
    @site.sources.create!(property: property, language: language, selected: true, algorithm_value: "manual=")
  end

  def save_value(page, source, value, status: "updated", manual: false)
    row = page.statements.create!(source: source, cache: value, selected_individual: true, status: "initial",
      status_origin: "condenser_refresh", manual: manual)
    row.update_columns(status: status, cache_refreshed: 2.days.ago)
    row.reload
  end

  def track(page)
    job = RefreshWebpageJob.new(page.id)
    job.refresh_cycle_id = @cycle.id
    job.enqueue
    job
  end

  test "a required Dates extraction failure is retained but other Events reach Databus" do
    bad_job = track(@bad)
    good_job = track(@good)
    before = @bad_date.attributes
    helper = ApplicationController.helpers
    helper.stubs(:trace_enabled_for_request?).returns(false)
    helper.expects(:run_dsl).once.returns([])
    bad_job.perform_now
    task = @cycle.tasks.find_by!(active_job_id: bad_job.job_id)
    assert_equal "completed_with_issues", task.status
    assert_includes task.error_message, "Event webpage #{@bad.id}"
    assert_includes task.error_message, "blank result"
    assert task.completed_at
    assert_equal "running", @cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
    good_job.perform_now
    assert_equal "ready", @cycle.reload.status
    assert_equal "succeeded", @cycle.tasks.find_by!(active_job_id: good_job.job_id).status
    assert_equal before["cache"], @bad_date.reload.cache
    assert_equal before["cache_refreshed"], @bad_date.cache_refreshed
    assert_equal "failed", @bad_date.fetch_provenance.dig("attempt", "result")
    assert_equal [@good.rdf_uri], EventsController.new.publishable_events(@site.seedurl)
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    ResourcesController.any_instance.stubs(:other_entities).returns([])
    ExportGraphToDatabus.expects(:save_on_s3).with do |**arguments|
      body = arguments.fetch(:jsonld)
      body.include?("publication-isolation-good") && !body.include?("publication-isolation-bad")
    end.returns(true)
    ExportGraphToDatabus.expects(:add_to_databus).returns(stub(code: "200"))
    ExportToArtsdataJob.perform_now(@site.seedurl, @cycle.root_url, @cycle.id)
    assert_equal "exported", @cycle.reload.status
    # Stale Redis delivery cannot reopen or retry a completed Event.
    bad_job.perform_now
    assert_equal "completed_with_issues", task.reload.status
    assert_raises(ArgumentError) { task.retry_after_review! }
  end

  test "ResourceList retry reports affected property and safe extraction reason without exposing raw values" do
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    list = @site.webpages.create!(url: "https://fixtures.example/list", rdf_uri: "footlight:publication-isolation-list",
      language: "en", rdfs_class: list_class)
    property = Property.create!(label: "Webpage URL List", uri: "urn:test:resource-list-urls", rdfs_class: list_class)
    uri_property = Property.create!(label: "URI List", uri: "urn:test:resource-list-uris", rdfs_class: list_class)
    job = RefreshWebpageJob.new(list.id, "resource_list")
    job.refresh_cycle_id = @cycle.id
    job.enqueue
    Distillator::RefreshRunner.stubs(:call).returns([{ "Property id #{property.id}" =>
      ["DSL returned blank result (possible parsing failure)", "unclassified private extracted value"] },
      { "Property id #{uri_property.id}" => ["ResourceList URL Source did not produce a valid, unique URL array",
        "Scrape aborted (LinkedDataLookupError): confidential response body"] }])

    error = assert_raises(Distillator::RefreshCycle::RefreshFailed) { job.perform_now }
    task = @cycle.tasks.find_by!(active_job_id: job.job_id)
    assert_equal "failed", task.status
    assert_equal "blocked", @cycle.reload.status
    assert_equal error.message, task.error_message
    assert_includes error.message, "ResourceList webpage #{list.id}"
    assert_includes error.message, "Property id #{property.id}"
    assert_includes error.message, "Webpage URL List"
    assert_match(/blank result/i, error.message)
    assert_includes error.message, "Property id #{uri_property.id}"
    assert_includes error.message, "URI List"
    assert_includes error.message, "valid, unique URL array"
    assert_includes error.message, "LinkedDataLookupError"
    refute_includes error.message, "unclassified private extracted value"
    refute_includes error.message, "confidential response body"
    assert_operator error.message.length, :<=, 500
    assert_no_enqueued_jobs only: AddWebpagesJob
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "refresh failure summary preserves unknown scope and acknowledges omitted Property groups" do
    formatter = Distillator::RefreshFailureMessage
    message = formatter.call(webpage: @bad, errors: [
      { "Property id #{@dates.property_id}" => ["DSL returned blank result (possible parsing failure)"],
        "unknown key containing sensitive input" => ["arbitrary sensitive failure payload"] }
    ])
    assert_includes message, "Property id #{@dates.property_id}"
    assert_includes message, "Unknown Property: Unclassified extraction error"
    refute_includes message, "sensitive"
    many = (1..20).map { |id| { "Property id #{id}" => ["DSL returned blank result (possible parsing failure)"] } }
    bounded = formatter.call(webpage: @bad, errors: many)
    assert_operator bounded.length, :<=, 500
    assert_match(/\+\d+ more Property groups/, bounded)
  end

  test "genuine infrastructure failure still blocks publication" do
    job = track(@bad)
    Distillator::RefreshRunner.stubs(:call).raises(ActiveRecord::ConnectionNotEstablished, "Database unavailable")
    assert_raises(ActiveRecord::ConnectionNotEstablished) { job.perform_now }
    assert_equal "failed", @cycle.tasks.find_by!(active_job_id: job.job_id).status
    assert_equal "blocked", @cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "empty required caches never make an Event publishable merely because status is updated" do
    @bad_date.update_columns(status: "updated", cache: '[""]')
    assert_equal [@good.rdf_uri], EventsController.new.publishable_events(@site.seedurl)
  end

  test "refresh-only completion accounts for Event defects without authorizing export" do
    @cycle.destroy!
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      operation_kind: "refresh_only", refresh_stage: "webpages", status: "running", queue_completed_at: Time.current)
    job = track(@bad)
    Distillator::RefreshRunner.stubs(:call).returns([{ "Property id #{@dates.property_id}" => ["No usable Dates"] }])
    job.perform_now
    assert_equal "completed_with_issues", @cycle.tasks.sole.status
    assert_equal "completed_without_publication", @cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end
end
