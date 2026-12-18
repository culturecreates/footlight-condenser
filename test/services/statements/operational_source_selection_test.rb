require "test_helper"

module Statements
  class OperationalSourceSelectionTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper

    setup do
      @previous_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @site = Website.create!(name: "Operational selection", seedurl: "operational-selection-fixture",
        graph_name: "https://fixtures.example/operational-selection", default_language: "en")
      @page = @site.webpages.create!(url: "https://fixtures.example/operational-selection/event",
        rdf_uri: "footlight:operational-selection-event", language: "en", rdfs_class: rdfs_classes(:one),
        archive_date: 1.year.from_now)
      @title = @site.sources.create!(property: properties(:four), language: "en",
        selected: true, algorithm_value: "manual=Selected title")
      clear_enqueued_jobs
    end

    teardown do
      clear_enqueued_jobs
      clear_performed_jobs
      ActiveJob::Base.queue_adapter = @previous_adapter
    end

    def dates_source(selected:, render_js: false)
      @site.sources.create!(property: properties(:ten), language: "en", selected: selected,
        render_js: render_js, algorithm_value: 'ruby=raise "unselected Dates must not execute"')
    end

    def saved_dates(source, selected:, manual: false)
      @page.statements.create!(source: source, selected_individual: selected, manual: manual,
        status: "initial", cache: ["2027-06-21T19:00:00-04:00"].to_json)
    end

    test "an individually unselected Statement overrides its selected Source default without erasing diagnosis" do
      source = dates_source(selected: true, render_js: true)
      row = saved_dates(source, selected: false)
      row.update_columns(fetch_provenance: { "attempt" => { "result" => "failed", "recorded_at" => Time.current.iso8601(6) } })
      before = row.reload.attributes
      chosen = RefreshWebpageStatementsService.operational_sources_for_webpage(@page)
      assert_equal [@title.id], chosen.map(&:id)
      assert_includes RefreshWebpageStatementsService.sources_for_webpage(@page).map(&:id), source.id
      assert_equal before, row.reload.attributes
    end

    test "an individually selected Statement remains operational even when its Source default is off" do
      source = dates_source(selected: false)
      row = saved_dates(source, selected: true)
      assert_includes RefreshWebpageStatementsService.operational_sources_for_webpage(@page).map(&:id), source.id
      helper = Object.new
      helper.define_singleton_method(:refresh_statement_helper) do |statement, _options|
        statement.errors.add(:base, "Selected Dates failed")
        { saved: false, errors: ["Selected Dates failed"] }
      end
      errors = RefreshWebpageStatementsService.new(refresh_helper: helper).call(
        webpage: @page, sources: [source], operational: true)
      assert errors.present?, "A genuine selected extraction failure must remain an operational failure"
      assert_equal row.cache, row.reload.cache
    end

    test "new Statements use defaults and protected manual values do not select rendered acquisition" do
      off = dates_source(selected: false, render_js: true)
      protected_source = dates_source(selected: true, render_js: true)
      row = saved_dates(protected_source, selected: true, manual: true)
      before = row.reload.attributes
      chosen = RefreshWebpageStatementsService.operational_sources_for_webpage(@page)
      assert_equal [@title.id], chosen.map(&:id)
      refute_includes chosen.map(&:id), off.id
      assert_equal before, row.reload.attributes
    end

    test "operational refresh never executes an unselected Dates Source and retains selected results" do
      source = dates_source(selected: false, render_js: true)
      row = saved_dates(source, selected: false)
      before = row.reload.attributes
      helper = Object.new
      seen = []
      helper.define_singleton_method(:refresh_statement_helper) do |statement, options|
        raise "Unselected Source reached the operational executor" if statement.source_id == source.id
        seen << [statement.source_id, options.fetch(:page_fetch).render_js]
        { saved: false }
      end
      errors = RefreshWebpageStatementsService.new(refresh_helper: helper).call(webpage: @page, operational: true)
      assert_empty errors
      assert_equal [[@title.id, false]], seen
      assert_equal before, row.reload.attributes
    end

    test "diagnostic execution can still inspect an unselected Source and return its failure" do
      source = dates_source(selected: false)
      helper = Object.new
      helper.define_singleton_method(:refresh_statement_helper) do |statement, _options|
        statement.errors.add(:base, "Diagnostic failure")
        { saved: false, errors: ["Diagnostic failure"] }
      end
      errors = RefreshWebpageStatementsService.new(refresh_helper: helper).call(
        webpage: @page, sources: [source])
      assert errors.present?
    end

    test "pending counterpart creates and refreshes shared evidence without selecting or blocking it" do
      @site.update!(default_language: "fr")
      @page.update!(resource_list_identity_pending: true)
      source = @site.sources.create!(property: properties(:ten), language: "", selected: true,
        algorithm_value: "manual=2027-06-21T19:00:00-04:00")
      helper = Object.new
      calls = []
      helper.define_singleton_method(:refresh_statement_helper) do |statement, options|
        calls << [statement.source_id, statement.selected_individual?, options.fetch(:page_fetch)]
        statement.cache = "evidence #{calls.size}"
        statement.save!
        { saved: true }
      end
      service = RefreshWebpageStatementsService.new(refresh_helper: helper)
      2.times do
        assert_empty service.call(webpage: @page, default_language: "fr", operational: true)
      end
      row = @page.statements.find_by!(source: source)
      assert_equal "evidence 4", row.cache
      refute row.selected_individual?
      assert_equal [@title.id, source.id, @title.id, source.id], calls.map(&:first)
      assert_equal [true, false, true, false], calls.map { |call| call[1] }
      assert_same calls[0][2], calls[1][2]
      assert_same calls[2][2], calls[3][2]
    end

    test "rendered pending evidence failure cannot change or fail selected extraction" do
      @site.update!(default_language: "fr")
      @page.update!(resource_list_identity_pending: true)
      source = @site.sources.create!(property: properties(:ten), language: "", selected: true, render_js: true,
        algorithm_value: 'ruby=raise "Evidence failure"')
      row = saved_dates(source, selected: false)
      before = row.reload.attributes
      seen = []
      helper = Object.new
      helper.define_singleton_method(:refresh_statement_helper) do |statement, options|
        seen << [statement.source_id, options.fetch(:page_fetch).render_js]
        statement.errors.add(:base, "Evidence failure") if statement.source_id == source.id
        { saved: false }
      end
      assert_empty RefreshWebpageStatementsService.new(refresh_helper: helper).call(
        webpage: @page, default_language: "fr", operational: true)
      assert_equal [[@title.id, false], [source.id, true]], seen
      assert_equal before, row.reload.attributes
    end

    test "protected pending shared evidence stays untouched" do
      @site.update!(default_language: "fr")
      @page.update!(resource_list_identity_pending: true)
      source = @site.sources.create!(property: properties(:ten), language: "", selected: true, render_js: true,
        algorithm_value: "manual=2027-06-21T19:00:00-04:00")
      row = saved_dates(source, selected: false, manual: true)
      assert_empty RefreshWebpageStatementsService.pending_evidence_sources_for_webpage(@page, default_language: "fr")
      assert_equal [@title.id], RefreshWebpageStatementsService.operational_sources_for_webpage(@page, default_language: "fr").map(&:id)
      assert row.reload.manual?
    end

    test "refresh-only completion retains failed unselected Dates and independent pending bilingual evidence" do
      @site.update!(default_language: "fr")
      @page.update!(resource_list_identity_pending: true)
      source = @site.sources.create!(property: properties(:ten), language: "", selected: true,
        algorithm_value: 'ruby=raise "independent evidence failure"')
      row = saved_dates(source, selected: false)
      before = row.reload.attributes
      cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
        operation_kind: "refresh_only", refresh_stage: "webpages", status: "running", queue_completed_at: Time.current)
      job = RefreshWebpageJob.new(@page.id)
      job.refresh_cycle_id = cycle.id
      job.enqueue
      Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
      helper = Object.new
      seen = []
      helper.define_singleton_method(:refresh_statement_helper) do |statement, _options|
        seen << [statement.source_id, statement.selected_individual?]
        if statement.source_id == source.id
          statement.errors.add(:base, "Independent evidence failure")
          { saved: false, errors: ["Independent evidence failure"] }
        else
          statement.cache = "Selected title"
          statement.save!
          { saved: true }
        end
      end
      ApplicationController.stubs(:helpers).returns(helper)
      job.perform_now
      assert_equal [[@title.id, true], [source.id, false]], seen
      assert_equal "succeeded", cycle.tasks.find_by!(active_job_id: job.job_id).status
      assert_equal "completed_without_publication", cycle.reload.status
      assert_equal "Selected title", @page.statements.find_by!(source: @title).cache
      refute row.reload.selected_individual?
      assert_equal before["cache"], row.cache
      assert_no_enqueued_jobs only: ExportToArtsdataJob
    end

    test "cycle and otherwise authorized export progress despite an unselected Dates failure" do
      source = dates_source(selected: false, render_js: true)
      row = saved_dates(source, selected: false)
      before = row.reload.attributes
      cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
        status: "running", queue_completed_at: Time.current)
      job = RefreshWebpageJob.new(@page.id)
      job.refresh_cycle_id = cycle.id
      job.enqueue
      Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
      job.perform_now
      assert_equal "succeeded", cycle.tasks.find_by!(active_job_id: job.job_id).status
      assert_equal "ready", cycle.reload.status
      assert_equal "Selected title", @page.statements.find_by!(source: @title).cache
      assert_equal before, row.reload.attributes
      ExportGraphToDatabus.expects(:export_events).with(@site.seedurl, cycle.root_url, refresh_cycle_id: cycle.id).returns(stub(code: "200"))
      ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
      assert_equal "exported", cycle.reload.status
    end
  end
end
