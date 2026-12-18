require "test_helper"

module Statements
  class OptionalOperationalExtractionTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper

    setup do
      @old_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @site = Website.create!(name: "Optional extraction", seedurl: "optional-extraction-fixture", default_language: "en")
      @page = @site.webpages.create!(url: "https://fixtures.example/optional-event", rdf_uri: "footlight:optional-event",
        language: "en", rdfs_class: rdfs_classes(:one), archive_date: 1.year.from_now)
      @title = @site.sources.create!(property: properties(:four), language: "en", selected: true, algorithm_value: "manual=Title")
      @helper = Object.new.extend(StatementsHelper)
      @helper.stubs(:trace_enabled_for_request?).returns(false)
      Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
      clear_enqueued_jobs
    end

    teardown do
      clear_enqueued_jobs
      clear_performed_jobs
      ActiveJob::Base.queue_adapter = @old_adapter
    end

    def source(label, algorithm: "manual=", datatype: nil, render_js: false)
      property = Property.create!(label: label, rdfs_class: @page.rdfs_class, uri: "urn:optional:#{label.parameterize}",
        value_datatype: datatype)
      @site.sources.create!(property: property, language: "en", selected: true, algorithm_value: algorithm, render_js: render_js)
    end

    def save_value(src, value, **options)
      row = @page.statements.create!(source: src, selected_individual: true, status: "initial",
        status_origin: "condenser_refresh", cache: value, **options)
      row.update_columns(status: "updated", cache_refreshed: 2.days.ago)
      row.reload
    end

    def run_service(*sources)
      RefreshWebpageStatementsService.new(refresh_helper: @helper).call(webpage: @page, sources: sources, operational: true)
    end

    test "empty value representations do not include zero false or substantive arrays" do
      [nil, "", "  ", [], [""], [nil, " "], '[""]', '[" ",null]', "null", '""', {}, "{}"].each do |value|
        assert EmptyValue.call(value), value.inspect
      end
      [0, false, "0", "false", ["", "content"], "[] content"].each { |value| refute EmptyValue.call(value), value.inspect }
    end

    test "selected optional blanks including manual literal and new labels never block a publication cycle" do
      blank = source("New optional property")
      value = save_value(blank, '[""]')
      title = save_value(@title, "Title")
      before = value.cache_changed
      cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
        status: "running", queue_completed_at: Time.current)
      job = RefreshWebpageJob.new(@page.id)
      job.refresh_cycle_id = cycle.id
      job.enqueue
      ApplicationController.stubs(:helpers).returns(@helper)
      job.perform_now
      assert_equal "succeeded", cycle.tasks.find_by!(active_job_id: job.job_id).status
      assert_equal "ready", cycle.reload.status
      assert_equal '[""]', value.reload.cache
      assert_equal before, value.cache_changed
      assert_equal "empty", value.fetch_provenance.dig("attempt", "result")
      assert_equal "Title", title.reload.cache
      ExportGraphToDatabus.expects(:export_events).with(@site.seedurl, cycle.root_url, refresh_cycle_id: cycle.id).returns(stub(code: "200"))
      ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
      assert_equal "exported", cycle.reload.status
    end

    test "all explicit empty shapes protect populated optional caches and unknown failures remain diagnostic" do
      src = source("Description", algorithm: "xpath=//p/text()")
      row = save_value(src, "Last good")
      before = row.attributes
      [[], "", [" "], '[""]', nil, ["abort_update", { error: "Publisher dependency failed" }]].each do |raw|
        @helper.stubs(:run_dsl).returns(raw)
        assert_empty run_service(src)
        row.reload
        assert_equal before["cache"], row.cache
        assert_equal before["cache_refreshed"], row.cache_refreshed
        assert_equal before["cache_changed"], row.cache_changed
        assert_equal before["status"], row.status
        assert_equal "failed", row.fetch_provenance.dig("attempt", "result")
      end
    end

    test "optional rendered or aborting Source cannot dictate mandatory fetch or stop later sources" do
      optional = source("Video Link", render_js: true)
      later = source("Another optional")
      calls = []
      helper = Object.new
      helper.define_singleton_method(:refresh_statement_helper) do |statement, options|
        calls << [statement.source_id, options[:page_fetch].render_js]
        if statement.source_id == optional.id
          raise ArgumentError, "Bad optional response"
        end
        { saved: false }
      end
      assert_empty RefreshWebpageStatementsService.new(refresh_helper: helper).call(webpage: @page,
        sources: [optional, @title, later], operational: true)
      assert_equal [[@title.id, false], [optional.id, true], [later.id, true]], calls
    end

    test "manual overrides are never executed and selected required extraction errors remain blocking" do
      optional = source("Description")
      row = save_value(optional, "", manual: true)
      before = row.attributes
      @helper.expects(:run_dsl).once.returns(["abort_update", { error: "Title extraction failed" }])
      assert run_service(optional, @title).present?
      assert_equal before, row.reload.attributes
    end

    test "valid physical Location makes VirtualLocation failure optional and vice versa" do
      physical = source("Location")
      virtual = source("VirtualLocation")
      row = save_value(physical, "Hall")
      assert OperationalRequirement.optional?(@page, virtual)
      refute OperationalRequirement.optional?(@page, physical)
      row.update_columns(cache: "[]")
      save_value(virtual, "https://example.org/live")
      assert OperationalRequirement.optional?(@page, physical)
      refute OperationalRequirement.optional?(@page, virtual)
    end

    test "blank export values are omitted rather than emitted or converted" do
      values = ["", [" "], '[""]', "null", '""', "[]", "{}", nil]
      statements = values.map do |value|
        { value: value, datatype: "xsd:anyURI", predicate: "http://schema.org/url", subject: "footlight:optional-event",
          webpage_class_name: "Event", rdfs_class_name: "Event", language: "" }
      end
      statements << { value: "Title", predicate: "http://schema.org/name", subject: "footlight:optional-event",
        webpage_class_name: "Event", rdfs_class_name: "Event", language: "" }
      graph = JsonldGenerator.build_graph(statements, { for_artsdata: true })
      assert_equal 2, graph.count
      assert_equal ["Title"], graph.query({ predicate: RDF::URI("http://schema.org/name") }).map { |triple| triple.object.to_s }
    end
  end
end
