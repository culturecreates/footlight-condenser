# frozen_string_literal: true

require "test_helper"
require "uri"

class Distillator::PublicationTracingTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  EVENT = "http://kg.footlight.io/resource/publication-trace-event".freeze
  ROOT = "https://condenser.example".freeze

  setup do
    @site = Website.create!(name: "Publication trace", seedurl: "publication-trace", default_language: "en")
    @payload = [{ "@id" => EVENT, "@type" => ["http://schema.org/Event"] }].to_json
    EventsController.any_instance.stubs(:publishable_events).returns([EVENT])
    JsonldGenerator.stubs(:dump_events).returns(@payload)
    ResourcesController.any_instance.stubs(:other_entities).returns([])
    JsonldGenerator.stubs(:dump_resources_besides_events).returns("[]")
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
  end

  test "same-instant deliveries have unique immutable versions and exact payload evidence" do
    client = mock("S3 client")
    Aws::S3::Client.expects(:new).times(4).returns(client)
    objects = {}
    client.expects(:put_object).times(4).with do |**options|
      assert_equal "*", options.fetch(:if_none_match)
      key = options.fetch(:key)
      refute objects.key?(key)
      objects[key] = options.fetch(:body)
      true
    end.returns(:saved)
    callbacks = []
    HTTParty.expects(:post).twice.with do |_url, **options|
      query = options.fetch(:query)
      callbacks << query.fetch(:reportCallbackUrl)
      assert_includes query.fetch(:downloadUrl), query.fetch(:version)
      true
    end.returns(stub(code: 201, parsed_response: {}))

    travel_to Time.utc(2026, 12, 17, 16) do
      2.times { assert_equal 201, ExportGraphToDatabus.export_events(@site.seedurl, ROOT).code }
    end
    rows = Distillator::Publication.where(website: @site).order(:id).to_a
    assert_equal 2, rows.map(&:version).uniq.size
    assert_equal 2, rows.map(&:dataset_uri).uniq.size
    assert_equal 2, callbacks.uniq.size
    rows.zip(callbacks).each do |publication, callback|
      payload_key = URI(publication.download_url).path.delete_prefix("/")
      stored = objects.fetch(payload_key)
      assert_equal Digest::SHA256.hexdigest(stored), publication.sha256
      assert_equal stored.bytesize, publication.byte_size
      assert_equal 1, publication.eligible_event_count
      assert_equal 1, publication.emitted_event_node_count
      manifest_key = URI(publication.manifest_url).path.delete_prefix("/")
      manifest = JSON.parse(objects.fetch(manifest_key))
      assert_equal [EVENT], manifest.fetch("emitted_event_rdf_ids")
      assert_equal publication.sha256, manifest.fetch("sha256")
      assert_equal publication.dataset_uri, manifest.fetch("dataset_uri")
      assert publication.stored_at
      assert publication.manifest_stored_at
      assert publication.submission_accepted_at
      assert_nil publication.registration_confirmed_at # HTTP success alone
      query = URI.decode_www_form(URI(callback).query).to_h
      assert_equal publication, Distillator::Publication.callback_publication(query.fetch("publication_token"), @site.seedurl)
      assert_nil Distillator::Publication.callback_publication(query.fetch("publication_token"), "other")
    end
  end

  test "manifest failure does not gate otherwise authorized Event delivery" do
    ExportGraphToDatabus.expects(:save_on_s3).with { |**arguments| arguments[:file] == "#{@site.seedurl}.json" }.returns(:saved)
    ExportGraphToDatabus.expects(:save_on_s3).with { |**arguments| arguments[:file] == Distillator::Publication::MANIFEST_FILE }.returns(nil)
    ExportGraphToDatabus.expects(:add_to_databus).returns(stub(code: 201, parsed_response: {}))
    assert_equal 201, ExportGraphToDatabus.export_events(@site.seedurl, ROOT).code
    publication = Distillator::Publication.where(website: @site).sole
    assert publication.submission_accepted_at
    assert_nil publication.manifest_stored_at
    assert_equal "NoUploadReceipt", publication.manifest_error
  end

  test "registration receipt is separate from import acknowledgement" do
    version = "2026-12-17T16-00-00.000001Z-known"
    dataset = "http://kg.artsdata.ca/databus/culture-creates/footlight/#{@site.seedurl}/#{version}#Dataset"
    ApplicationController.helpers.stubs(:make_databus_version).returns(version)
    ExportGraphToDatabus.stubs(:save_on_s3).returns(:saved)
    ExportGraphToDatabus.expects(:add_to_databus).returns(stub(code: 201, parsed_response: { "dataset" => dataset }))
    assert_equal 201, ExportGraphToDatabus.export_events(@site.seedurl, ROOT).code
    publication = Distillator::Publication.where(website: @site).sole
    assert publication.registration_confirmed_at
    assert_empty publication.messages
    assert_equal "unverified", Health::ArtsdataExportEvidence.call(website: @site).dig(:stages, :import, :status)
  end

  test "failed payload storage cannot produce a Databus submission" do
    ExportGraphToDatabus.expects(:save_on_s3).once.returns(nil)
    ExportGraphToDatabus.expects(:add_to_databus).never
    assert_nil ExportGraphToDatabus.export_events(@site.seedurl, ROOT)
    publication = Distillator::Publication.where(website: @site).sole
    assert_equal "s3_upload", publication.failure_stage
    assert_nil publication.submission_attempted_at
  end

  test "registration mismatch is not a successful publication" do
    ExportGraphToDatabus.stubs(:save_on_s3).returns(:saved)
    ExportGraphToDatabus.expects(:add_to_databus).returns(stub(code: 201, parsed_response: { "dataset" => "other" }))
    assert_raises(ArgumentError) { ExportGraphToDatabus.export_events(@site.seedurl, ROOT) }
    publication = Distillator::Publication.where(website: @site).sole
    assert_equal "dataset_identity_mismatch", publication.failure_stage
    assert_nil publication.submission_accepted_at
    assert_nil publication.registration_confirmed_at
  end

  test "manifest cannot be registered as an RDF payload" do
    HTTParty.expects(:post).never
    assert_raises(Distillator::PublicationPolicy::Denied) do
      ExportGraphToDatabus.add_to_databus(group: "footlight", artifact: @site.seedurl, version: "2026-12-17",
        download_url: "https://data.culturecreates.com/databus/culture-creates/footlight/#{@site.seedurl}/2026-12-17/#{Distillator::Publication::MANIFEST_FILE}",
        download_file: Distillator::Publication::MANIFEST_FILE, report_callback_url: ROOT)
    end
  end
end
