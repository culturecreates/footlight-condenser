# frozen_string_literal: true

require "test_helper"

class StrictPairingVerificationJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @original_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Automatic bilingual verification", seedurl: "strict-job-qa",
      graph_name: "https://example.org/strict-job", default_language: "en",
      pairing_verification_mode: "strict")
  end

  teardown do
    ActiveJob::Base.queue_adapter = @original_queue_adapter
  end

  test "verified snapshot records evidence and enqueues imports for both languages" do
    result = ResourceLists::StrictPairingVerification::Result.new(status: "verified",
      digest: "a" * 64, list_ids: [111, 222], reason: nil,
      rows: [{ key: "urn:event:1", status: "agree",
        en: { url: "https://example.org/en/1", dates: ["2027-05-12"] },
        fr: { url: "https://example.org/fr/1", dates: ["2027-05-12"] } }])
    ResourceLists::StrictPairingVerification.expects(:call).with(website: @site).returns(result)
    assert_difference("PairingVerificationRun.count", 1) do
      assert_enqueued_jobs 2, only: AddWebpagesJob do
        StrictPairingVerificationJob.perform_now(@site.id)
      end
    end
    run = PairingVerificationRun.latest_for(@site)
    assert_equal "verified", run.status
    assert_equal ["agree"], run.details.fetch("rows").map { |item| item["status"] }
    enqueued = enqueued_jobs.select { |job| job[:job] == AddWebpagesJob }
    assert_equal [111, 222], enqueued.map { |job| job[:args].first }.sort
  end

  test "conflicting dates record blocker without enqueuing imports" do
    result = ResourceLists::StrictPairingVerification::Result.new(status: "blocked",
      digest: "b" * 64, list_ids: [], reason: "Different dates",
      rows: [{ key: "urn:event:1", status: "disagree" }])
    ResourceLists::StrictPairingVerification.expects(:call).with(website: @site).returns(result)
    assert_no_enqueued_jobs(only: AddWebpagesJob) do
      StrictPairingVerificationJob.perform_now(@site.id)
    end
    assert_equal "blocked", PairingVerificationRun.latest_for(@site).status
  end

  test "Fast mode does not run automatic strict verification" do
    @site.update!(pairing_verification_mode: "fast")
    ResourceLists::StrictPairingVerification.expects(:call).never
    assert_no_difference("PairingVerificationRun.count") do
      StrictPairingVerificationJob.perform_now(@site.id)
    end
  end
end
