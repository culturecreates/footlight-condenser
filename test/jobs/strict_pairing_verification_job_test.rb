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

  test "verified snapshot records evidence without authorizing imports" do
    result = ResourceLists::StrictPairingVerification::Result.new(status: "verified",
      digest: ResourceLists::StrictPairingVerification.current_digest(@site), list_ids: [111, 222], reason: nil,
      rows: [{ key: "urn:event:1", status: "agree",
        en: { url: "https://example.org/en/1", dates: ["2027-05-12"] },
        fr: { url: "https://example.org/fr/1", dates: ["2027-05-12"] } }])
    ResourceLists::StrictPairingVerification.expects(:call).with(website: @site).returns(result)
    assert_difference("PairingVerificationRun.count", 1) do
      assert_no_enqueued_jobs only: AddWebpagesJob do
        StrictPairingVerificationJob.perform_now(@site.id)
      end
    end
    run = PairingVerificationRun.latest_for(@site)
    assert_equal "verified", run.status
    assert_equal ["agree"], run.details.fetch("rows").map { |item| item["status"] }
    assert_equal [111, 222], run.details.fetch("list_ids")
  end

  test "conflicting dates record blocker without enqueuing imports" do
    result = ResourceLists::StrictPairingVerification::Result.new(status: "blocked",
      digest: ResourceLists::StrictPairingVerification.current_digest(@site), list_ids: [], reason: "Different dates",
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

  test "work completed against an obsolete configuration cannot supersede current evidence" do
    digest = ResourceLists::StrictPairingVerification.current_digest(@site)
    result = ResourceLists::StrictPairingVerification::Result.new(status: "verified", digest: digest, rows: [], list_ids: [])
    @site.update!(default_language: "fr")
    ResourceLists::StrictPairingVerification.expects(:call).returns(result)
    assert_no_difference("PairingVerificationRun.count") { StrictPairingVerificationJob.perform_now(@site.id) }
  end

  test "verification records are append-only while their website exists" do
    run = PairingVerificationRun.create!(website: @site, status: "verified", snapshot_digest: "a" * 64)
    refute run.update(status: "blocked")
    refute run.destroy
    assert_equal "verified", run.reload.status
    @site.destroy!
    refute PairingVerificationRun.exists?(run.id)
  end
end
