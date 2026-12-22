require "test_helper"
require "rake"

class DistillatorTransitionTaskTest < ActiveSupport::TestCase
  setup do
    Distillator::TransitionQueueHealth.stubs(:call).returns(Distillator::TransitionQueueHealth::Result.new(ok?: true, message: "Live test worker"))
    Distillator::TransitionEvidence.delete_all
    Distillator::FetchCache.delete_all
    Website.where(seedurl: "task-runner-site").find_each(&:destroy)

    Rails.application.load_tasks unless Rake::Task.task_defined?("distillator:transition:check")
    @check_task = Rake::Task["distillator:transition:check"]
    @preflight_task = Rake::Task["distillator:transition:preflight"]
    @check_task.reenable
    @preflight_task.reenable
  end

  test "operator can record a production cutover without running validation or changing serving mode" do
    website = websites(:two)
    website.update_column(:distillator_mode, "active")
    values = { "WEBSITE_ID" => website.id.to_s, "CUTOVER_AT" => 1.day.ago.iso8601,
      "OPERATOR" => "Test operator", "EVIDENCE" => "Deployment 42" }
    previous = values.keys.to_h { |key| [key, ENV[key]] }
    ENV.update(values)
    task = Rake::Task["distillator:confirm_cutover"]
    task.reenable

    assert_no_difference "Distillator::TransitionRun.count" do
      assert_difference "Distillator::RolloutEvent.count", 1 do
        capture_io { task.invoke }
      end
    end

    cutover = Distillator::VerifiedCutover.for_websites([website.id]).fetch(website.id)
    assert_equal Time.iso8601(values.fetch("CUTOVER_AT")), cutover.completed_at
    assert_equal "Test operator", cutover.event.actor
    assert_equal "Deployment 42", cutover.event.reason
    assert_equal "active", website.reload.distillator_mode
  ensure
    previous&.each { |key, value| value ? ENV[key] = value : ENV.delete(key) }
  end

  test "task prints operator facing check summary and detail path" do
    website = Website.create!(
      name: "Task runner site",
      seedurl: "task-runner-site",
      graph_name: "https://example.org/task-runner-site",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://task-runner-site.example/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:task-runner-site", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url,
      health_status: "healthy"
    )
    Distillator::TransitionCheckRunner.expects(:call).with(website: website.id).returns(
      OpenStruct.new(website: website)
    )
    Distillator::TransitionCheck.expects(:call).with(website: website).returns(
      OpenStruct.new(fetch: :passed, statements: :missing, export: :missing, status: :review)
    )

    stdout, = capture_io do
      @check_task.invoke(website.id)
    end

    assert_includes stdout, "Fetch: Passed"
    assert_includes stdout, "Statements: Missing"
    assert_includes stdout, "Export: Missing"
    assert_includes stdout, "Overall: Needs review"
    assert_includes stdout, "Open: /distillator/shadow_report/#{website.id}"
  end

  test "task forwards explicit sample and field policies" do
    keys = %w[SAMPLE_MODE SAMPLE_SIZE STRICTNESS]
    previous = keys.to_h { |key| [key, ENV[key]] }
    ENV["SAMPLE_MODE"] = "all"
    ENV.delete("SAMPLE_SIZE")
    ENV["STRICTNESS"] = "strict"
    website = websites(:two)
    Distillator::TransitionCheckRunner.expects(:call).with(website: website.id,
      check_options: { sample_mode: "all", strictness: "strict" }).returns(OpenStruct.new(website: website))
    Distillator::TransitionCheck.expects(:call).with(website: website).returns(
      OpenStruct.new(fetch: :passed, statements: :passed, export: :passed, status: :ready))
    output, = capture_io { @check_task.invoke(website.id) }
    assert_includes output, "All active public webpages of publishable events"
    assert_includes output, "Strict: differences in any selected field block activation"
  ensure
    previous&.each { |key, value| value ? ENV[key] = value : ENV.delete(key) }
  end

  test "preflight task prints second production readiness checks without fetching" do
    Distillator::FetchCacheStore.expects(:fetch).never
    Distillator::FetchService.expects(:fetch).never
    Distillator::NativeFetch.expects(:call).never
    Distillator::FetchShadowComparator.expects(:call).never
    HTTParty.expects(:get).never
    ApplicationController.helpers.stubs(:get_wringer_url_per_environment).returns("http://wringer.example")

    stdout, = capture_io do
      @preflight_task.invoke
    end

    assert_includes stdout, "Database: OK"
    assert_includes stdout, "Queue adapter:"
    assert_includes stdout, "Transition worker: Live test worker"
    assert_includes stdout, "Rollout modes: legacy/shadow/active available"
    assert_includes stdout, "Default mode: legacy"
    assert_includes stdout, "Cache table: OK"
    assert_includes stdout, "Transition Report route: OK"
    assert_includes stdout, "Compare route: OK"
    assert_includes stdout, "Wringer inspection base: configured"
  end

  test "preflight task prints staging rollout mode failure when staging has invalid operational websites" do
    previous_runtime = ENV["DISTILLATOR_RUNTIME"]
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    Website.update_all(distillator_mode: "shadow")
    ApplicationController.helpers.stubs(:get_wringer_url_per_environment).returns("http://wringer.example")
    Website.create!(
      name: "Task preflight legacy",
      seedurl: "task-preflight-legacy",
      graph_name: "https://example.org/task-preflight-legacy",
      default_language: "en",
      distillator_mode: "legacy"
    )

    error = nil
    stdout, = capture_io do
      error = assert_raises(Distillator::ProductionPreflight::Failure) do
        @preflight_task.invoke
      end
    end

    assert_includes stdout, "Staging rollout modes: Staging requires operational Websites to be Shadow or Active. FAILED"
    assert_match(/\(\d+ inspected; \d+ compliant; 1 invalid websites; \d+ excluded\)/, stdout)
    assert_includes stdout, "Preflight: FAILED"
    assert_equal "Second-production preflight failed", error.message
  ensure
    ENV["DISTILLATOR_RUNTIME"] = previous_runtime
  end

  test "preflight task passes with excluded legacy websites" do
    previous_runtime = ENV["DISTILLATOR_RUNTIME"]
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    Website.update_all(distillator_mode: "shadow")
    ApplicationController.helpers.stubs(:get_wringer_url_per_environment).returns("http://wringer.example")
    inactive = Website.create!(name: "Dormant publisher", seedurl: "task-dormant-publisher",
      graph_name: "https://example.org/task-dormant-publisher", default_language: "en",
      operational_status: "inactive", distillator_mode: "legacy")
    template = Website.create!(name: "Example template", seedurl: "task-publisher-template",
      graph_name: "https://example.org/task-publisher-template", default_language: "en",
      distillator_mode: "legacy")

    stdout, = capture_io { @preflight_task.invoke }

    assert_includes stdout, "Staging rollout modes: Staging requires operational Websites to be Shadow or Active. OK"
    counts = stdout.match(/\((\d+) inspected; (\d+) compliant; 0 invalid websites; (\d+) excluded\)/)
    assert_not_nil counts
    assert_equal counts[1], counts[2]
    assert_operator counts[3].to_i, :>=, 2
    assert_equal "legacy", inactive.reload.distillator_mode
    assert_equal "legacy", template.reload.distillator_mode
  ensure
    ENV["DISTILLATOR_RUNTIME"] = previous_runtime
  end

  test "preflight task raises with clear failure output" do
    failing_result = Distillator::ProductionPreflight::Result.new(
      entries: [
        Distillator::ProductionPreflight::Entry.new(label: "Database", value: "FAILED (boom)", ok: false)
      ]
    )
    Distillator::ProductionPreflight.stubs(:call).returns(failing_result)

    error = nil
    stdout, = capture_io do
      error = assert_raises(Distillator::ProductionPreflight::Failure) do
        @preflight_task.invoke
      end
    end

    assert_includes stdout, "Database: FAILED (boom)"
    assert_includes stdout, "Preflight: FAILED"
    assert_equal "Second-production preflight failed", error.message
  end
end
