require "test_helper"

class EventLifecycle::ClassifierTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def policy(mode: "publisher_marker", undated: "allow_with_marker")
    EventLifecycle::Policy.new(seedurl: "synthetic-museum", profile: "fixture", inherited: false,
      configuration: { "mode" => mode, "undated" => undated },
      markers: { "fr" => { "dsl" => "xpath=//aside/text()", "equals" => ["Terminé"] } })
  end

  def classify(dates, marker: true, policy: self.policy, status: dates.empty? ? "undated" : "dated")
    EventLifecycle::Classifier.call(policy: policy, language: "fr", status: status, dates: dates,
      marker_values: marker ? ["Terminé"] : [], today: Date.new(2026, 12, 7))
  end

  test "explicit markers and Dates-only opt-in obey the same conservative Date boundaries" do
    [[], ["2026-11-01"], ["2026-12-07"], ["2027-01-01"], ["broken"]].each do |dates|
      result = classify(dates)
      expected = dates.empty? || dates == ["2026-11-01"] ? "exclude" : "hold"
      assert_equal expected, result.decision, dates.inspect
      assert_equal policy.digest, result.policy_digest
    end
    assert_equal "hold", classify([], policy: policy(undated: "hold")).decision
    assert_equal "hold", classify([], marker: false).decision
    assert_equal "hold", classify(["2026-11-01"], marker: false).decision
    assert_equal "retain", classify(["2027-01-01"], marker: false).decision
    dates_only = policy(mode: "past_dates", undated: "hold")
    assert_equal "exclude", classify(["2026-11-01"], marker: false, policy: dates_only).decision
    assert_equal "hold", classify([], marker: false, policy: dates_only).decision
    assert_equal "retain", classify(["2027-01-01"], marker: false, policy: dates_only).decision
  end

  test "aborted unavailable inconsistent and partially invalid Dates never become historical" do
    ["unavailable", "aborted", nil].each { |status| assert_equal "hold", classify([], status: status).decision }
    assert_equal "hold", classify([], status: "dated").decision
    assert_equal "hold", classify(["2026-11-01"], status: "undated").decision
    assert_equal "hold", classify(["2026-11-01", "broken"]).decision
    assert_equal "hold", classify(["2026-11-01", "2027-01-01"]).decision
  end
end
