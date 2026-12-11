require "test_helper"

class Dsl::Tracing::RefreshReceiptTest < ActiveSupport::TestCase
  test "receipt distinguishes extraction, formatted candidate, and save outcome" do
    statement = statements(:one)
    code = "$array.map { |x| x.upcase }"
    output = (1..12).map { |i| "Event #{i} #{'x' * 100}" }
    receipt = Dsl::Tracing::RefreshReceipt.build(statement: statement, result: {
      data: output, saved: false, errors: ["format rejected"], trace_formatted_candidate: { "complete" => true, "value" => ["candidate"] },
      trace: [{ step: 1, type: "ruby", code: code, input_full: [], output_full: output, probe: { skipped: true } }]
    })
    assert_equal "completed", receipt["outcome"]
    assert_equal "refresh failed", receipt["decision"]
    assert_equal code, receipt.dig("steps", 0, "code")
    assert_equal output, receipt.dig("steps", 0, "output", "value")
    assert_equal ["candidate"], receipt.dig("formatted_candidate", "value")
    assert_equal statement.cache, receipt.dig("saved_value", "value")
    assert_nil receipt.dig("steps", 0, "probe")
  end

  test "limits preserve an explicit failure and mark incomplete values" do
    events = (1..45).map { |i| { step: i, type: "ruby", code: "x" * 20_000, output_full: "y" * 9_000 } }
    events.last[:error_message] = "later failure"
    receipt = Dsl::Tracing::RefreshReceipt.build(statement: statements(:one), result: { data: [], saved: false, trace: events })
    assert_equal 40, receipt["steps"].size
    assert_equal 5, receipt["omitted_steps"]
    assert_equal 45, receipt["steps"].last["step"]
    assert_equal "later failure", receipt["steps"].last.dig("error", "value")
    assert receipt["steps"].first["code_partial"]
    assert_equal false, receipt["steps"].first.dig("output", "complete")
    assert_equal "aborted", receipt["outcome"]
  end

  test "empty trace does not claim extraction completed" do
    receipt = Dsl::Tracing::RefreshReceipt.build(statement: statements(:one), result: { saved: false, errors: ["manual"] })
    assert_equal "not captured", receipt["outcome"]
    assert_equal "refresh failed", receipt["decision"]
    assert receipt.dig("result", "unavailable")
  end

  test "receipt handle is scoped and invalid or missing handles are rejected" do
    statement = statements(:one)
    receipt = Dsl::Tracing::RefreshReceipt.build(statement: statement, result: { saved: false })
    token = Dsl::Tracing::RefreshReceiptStore.store(receipt)
    assert_equal receipt, Dsl::Tracing::RefreshReceiptStore.load(token, statement: statement)
    assert_raises(Dsl::Tracing::RefreshReceiptStore::Unavailable) { Dsl::Tracing::RefreshReceiptStore.load(token, statement: statements(:two)) }
    assert_raises(Dsl::Tracing::RefreshReceiptStore::Unavailable) { Dsl::Tracing::RefreshReceiptStore.load("../bad", statement: statement) }
    assert_raises(Dsl::Tracing::RefreshReceiptStore::Unavailable) { Dsl::Tracing::RefreshReceiptStore.load("0" * 48, statement: statement) }
  end
end
