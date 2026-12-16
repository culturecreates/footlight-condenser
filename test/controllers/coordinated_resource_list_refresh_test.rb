require "test_helper"

class CoordinatedResourceListRefreshControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @original_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @website = Website.create!(name: "Configured discovery", seedurl: "configured-discovery", default_language: "en",
      graph_name: "https://example.org/configured", distillator_mode: "shadow")
    list_class = RdfsClass.create!(name: "ResourceList")
    RdfsClass.create!(name: "Event")
    @page = @website.webpages.create!(url: "https://example.org/sitemap.xml", language: "en",
      rdf_uri: "urn:configured:list", rdfs_class: list_class)
    property = Property.create!(rdfs_class: list_class, label: "RDF Class", uri: "urn:configured:class")
    source = @website.sources.create!(property: property, selected: true, language: "en", algorithm_value: "manual=Event")
    @page.statements.create!(source: source, selected_individual: true, status: "ok", cache: "Event")
    @plan = { @page.id.to_s => { "mode" => "single" } }
    clear_enqueued_jobs
  end

  teardown do
    ActiveJob::Base.queue_adapter = @original_queue_adapter
  end

  test "settings accept and persist a reviewed collection plan and eligibility options" do
    assert_no_enqueued_jobs do
      patch website_path(@website), params: { website: { distillator_mode: "shadow",
        resource_list_refresh_plan: JSON.generate(@plan), auto_pair_events: "1", exclude_past_events: "1" } }
    end
    assert_redirected_to website_path(@website)
    assert_equal @plan, @website.reload.resource_list_refresh_plan
    assert @website.auto_pair_events?
    assert @website.exclude_past_events?
    get website_path(@website)
    assert_response :success
    assert_select "#resource-list-refresh form[action='#{refresh_resource_lists_website_path(@website)}']", count: 1
  end

  test "saving pairing and historical settings never starts a refresh or changes existing statements" do
    original = @page.statements.pluck(:id, :source_id, :cache, :selected_individual, :manual, :status)
    identity = @page.rdf_uri
    assert_no_difference ["ResourceListRefreshRun.count", "Webpage.count", "Statement.count"] do
      assert_no_enqueued_jobs do
        [{ auto_pair_events: "1", exclude_past_events: "0" },
         { auto_pair_events: "1", exclude_past_events: "1" },
         { auto_pair_events: "0", exclude_past_events: "1" },
         { auto_pair_events: "1", exclude_past_events: "1" }].each do |settings|
          patch website_path(@website, format: :json), params: { website: settings }
          assert_response :ok
          assert_equal settings[:auto_pair_events] == "1", @website.reload.auto_pair_events?
          assert_equal settings[:exclude_past_events] == "1", @website.exclude_past_events?
        end
      end
    end
    assert_equal original, @page.statements.pluck(:id, :source_id, :cache, :selected_individual, :manual, :status)
    assert_equal identity, @page.reload.rdf_uri
  end

  test "language mode changes via website form without dropping retained ResourceList configuration" do
    @website.update!(resource_list_refresh_plan: @plan, auto_pair_events: true)
    patch website_path(@website), params: { website: { resource_list_language_mode: "single" } }
    assert_redirected_to website_path(@website)
    assert_equal "single", @website.reload.resource_list_language_mode
    assert_equal @plan, @website.resource_list_refresh_plan.except("__language_mode")
    patch website_path(@website), params: { website: { resource_list_language_mode: "all" } }
    assert_redirected_to website_path(@website)
    assert_equal "all", @website.reload.resource_list_language_mode
    assert_equal @plan, @website.resource_list_refresh_plan
    patch website_path(@website), params: { website: { resource_list_language_mode: "bilingual" } }
    assert_response :success # Missing FR ResourceList must not enable an unsafe bilingual mode.
    assert_equal "all", @website.reload.resource_list_language_mode
    assert_equal @plan, @website.resource_list_refresh_plan
  end

  test "invalid JSON and incomplete plans do not change saved settings" do
    ["{broken", JSON.generate("999" => { "mode" => "single" })].each do |config|
      patch website_path(@website), params: { website: { distillator_mode: "shadow", resource_list_refresh_plan: config } }
      assert_response :success # existing HTML validation rerender contract
      assert_equal({}, @website.reload.resource_list_refresh_plan)
    end
  end

  test "refresh requires configuration and queues one site-wide import when configured" do
    assert_no_enqueued_jobs do
      post refresh_resource_lists_website_path(@website)
    end
    @website.update!(resource_list_refresh_plan: @plan)
    assert_enqueued_with(job: CoordinatedResourceListRefreshJob, args: [@website.id]) do
      post refresh_resource_lists_website_path(@website)
    end
    assert_redirected_to website_path(@website, anchor: "resource-list-refresh")
  end

  test "pairing progress is passive, resumable, and scoped to the selected website" do
    @website.update!(resource_list_refresh_plan: @plan, auto_pair_events: true)
    other = Website.create!(name: "Other progress", seedurl: "other-progress", default_language: "fr")
    other.resource_list_refresh_runs.create!(status: "failed", error_message: "Private unrelated error")
    old = @website.resource_list_refresh_runs.create!(status: "imported", completed_at: 1.hour.ago,
      details: { "snapshot" => { "configuration_digest" => "old", "candidates" => [] },
        "acquired_webpage_ids" => [], "held_candidates" => {} })
    assert_no_enqueued_jobs do
      get check_pairing_website_path(@website, follow_after: old.id)
      assert_response :success
      assert_select ".pairing-workflow-report[data-workflow-follow]", 1
      assert_select ".pairing-workflow-report [data-workflow-state='queued']", text: /Waiting for new discovery worker/
      assert_select "#website-check-pairing > p > a[href='#{website_path(@website)}']", text: "Back to website", count: 1
      refute_includes response.body, "Private unrelated error"

      get check_pairing_website_path(@website, format: :json), params: { follow_after: old.id }
      assert_response :success
      assert_equal "no-store", response.headers["Cache-Control"]
      data = response.parsed_body
      assert_equal false, data["finished"]
      assert_includes data["html"], "Waiting for new discovery worker"

      current = @website.resource_list_refresh_runs.create!(status: "running",
        details: { "snapshot" => { "configuration_digest" => "new", "candidates" => [] },
          "acquired_webpage_ids" => [], "held_candidates" => {} })
      get check_pairing_website_path(@website, format: :json), params: { follow_after: old.id }
      assert_response :success
      assert_equal false, response.parsed_body["finished"]
      assert_includes response.parsed_body["html"], "Run ##{current.id}"

      current.update!(status: "imported_with_issues", completed_at: Time.current,
        details: current.details.merge("held_candidates" => { "https://example.org/held" => "review" }))
      get check_pairing_website_path(@website, format: :json), params: { follow_after: old.id }
      assert_response :success
      assert_equal true, response.parsed_body["finished"]
      assert_includes response.parsed_body["html"], "Completed with holds"
      assert_includes response.parsed_body["html"], "1"
    end
  end

  test "pairing progress retains the last success after a failed attempt without writing to Events" do
    @website.update!(resource_list_refresh_plan: @plan, auto_pair_events: true)
    initial = @website.resource_list_refresh_runs.create!(status: "imported", completed_at: 1.hour.ago,
      details: { "snapshot" => { "configuration_digest" => "old", "candidates" => [] },
        "acquired_webpage_ids" => [], "held_candidates" => {} })
    failed = @website.resource_list_refresh_runs.create!(status: "failed", error_message: "Network blocked",
      completed_at: Time.current)
    assert_no_difference ["Webpage.count", "Statement.count", "ResourceListRefreshRun.count"] do
      get check_pairing_website_path(@website, format: :json)
      assert_response :success
      assert_equal true, response.parsed_body["finished"]
      assert_includes response.parsed_body["html"], "Run ##{failed.id}"
      assert_includes response.parsed_body["html"], "run ##{initial.id}"
      assert_includes response.parsed_body["html"], "Network blocked"
    end
  end

  test "retry expires only this website's exclusion and does not remove its evidence" do
    @website.update!(resource_list_refresh_plan: @plan)
    exclusion = @website.resource_list_exclusions.create!(url: "https://example.org/old", language: "en",
      configuration_digest: "a" * 64, checked_at: Time.current, retry_at: 7.days.from_now, evidence: { proof: "empty Dates" })
    assert_enqueued_with(job: CoordinatedResourceListRefreshJob, args: [@website.id]) do
      post retry_resource_list_exclusion_website_path(@website), params: { exclusion_id: exclusion.id }
    end
    assert exclusion.reload.retry_at <= Time.current
    assert_equal({ "proof" => "empty Dates" }, exclusion.evidence)
    foreign = Website.create!(name: "Foreign", seedurl: "foreign", graph_name: "https://example.org/foreign")
    assert_no_enqueued_jobs do
      assert_raises(ActiveRecord::RecordNotFound) do
        post retry_resource_list_exclusion_website_path(foreign), params: { exclusion_id: exclusion.id }
      end
    end
  end

  test "explicit retry marks an unlisted policy-archived page for backlog rechecking" do
    @website.update!(resource_list_refresh_plan: @plan)
    page = @website.webpages.create!(url: "https://example.org/en/old-unlisted", language: "en",
      rdfs_class: RdfsClass.find_by!(name: "Event"), rdf_uri: "urn:old-unlisted",
      archive_date: 1.day.ago)
    receipt = @website.resource_list_exclusions.create!(url: page.url, language: "en",
      reason: "past_event", configuration_digest: "a" * 64, checked_at: Time.current,
      retry_at: 7.days.from_now, evidence: { past_event: { kind: "site_past_event_marker" } })
    check = @website.resource_list_historical_checks.create!(webpage: page,
      configuration_digest: "a" * 64, checked_at: Time.current, status: "archived",
      evidence: { positive: true })

    assert_enqueued_with(job: CoordinatedResourceListRefreshJob, args: [@website.id]) do
      post retry_resource_list_exclusion_website_path(@website), params: { exclusion_id: receipt.id }
    end
    assert_redirected_to website_path(@website)
    assert receipt.reload.retry_at <= Time.current
    assert check.reload.evidence["retry_requested_at"].present?
    assert_equal true, check.evidence["positive"]
    assert page.reload.archive_date.past?
  end

  test "scheduled discovery queues one coordinated job and retains monitoring receipts" do
    @website.update!(resource_list_refresh_plan: @plan, monitorable: true)
    assert_enqueued_jobs 1, only: CoordinatedResourceListRefreshJob do
      BatchJobsController.new.check_for_new_webpages_jobs(@website.seedurl, scheduled: true)
    end
    assert ResourceListMonitoringState.exists?(website: @website, webpage: @page)
    assert_no_enqueued_jobs only: RefreshWebpageJob
  end
  test "configured Website shows discovery first and keeps migration, QA and maintenance separate" do
    @website.update!(resource_list_refresh_plan: @plan, auto_pair_events: true)
    get website_path(@website)
    assert_response :success
    assert_select "#resource-list-refresh [data-workflow-state='not_run']", text: "Not run"
    assert_select "#resource-list-refresh", text: /No coordinated discovery has run yet/
    assert_select "#resource-list-refresh form[action='#{refresh_resource_lists_website_path(@website)}']", count: 1
    assert_select "#resource-list-refresh a[href='#{check_pairing_website_path(@website)}']", count: 0
    assert_select "#website-transition-workflow:not([open])", count: 1
    assert_select "#website-maintenance:not([open])", count: 1
    assert_select "#website-maintenance a[href='#{check_for_new_webpages_batch_jobs_path(seedurl: @website.seedurl)}']", count: 0
    # The general Events navigation is discoverable before discovery runs.
    # It must not be mistaken for a contextual recommendation to inspect holds.
    assert_select 'nav[aria-label="Current website"] a[href=?]', check_pairing_website_path(@website), text: "Bilingual pairing", count: 1
    assert_select "a[href='#{check_pairing_website_path(@website)}']", count: 1

    @website.resource_list_refresh_runs.create!(status: "imported_with_issues", completed_at: Time.current,
      details: { "snapshot" => { "configuration_digest" => "previous", "candidates" => [] },
        "acquired_webpage_ids" => [],
        "held_candidates" => { "https://example.org/unpaired" => "missing counterpart" } })
    get website_path(@website)
    assert_response :success
    assert_select "#resource-list-refresh a[href='#{check_pairing_website_path(@website)}']",
      text: "Inspect pairing issues", count: 1
  end

  test "Website status distinguishes a failed new check from a retained completed import" do
    @website.update!(resource_list_refresh_plan: @plan, auto_pair_events: true)
    @website.resource_list_refresh_runs.create!(status: "imported_with_issues", completed_at: 2.hours.ago,
      details: { "snapshot" => { "configuration_digest" => "old", "candidates" => [] },
        "acquired_webpage_ids" => [], "held_candidates" => { "https://example.org/held" => "missing counterpart" } })
    @website.resource_list_refresh_runs.create!(status: "failed", error_message: "Temporary source failure")
    ResourceLists::DiscoveryConfiguration.stubs(:digest).with(@website).returns("new")
    get website_path(@website)
    assert_response :success
    assert_select "#resource-list-refresh [data-workflow-state='failed']", text: "Failed"
    assert_select "#resource-list-refresh", text: /retained after a newer incomplete\/failed attempt/
    assert_select "#resource-list-refresh", text: /Settings or DSL changed/
    assert_select "#resource-list-refresh [role=alert]", text: "Temporary source failure"
  end

end
