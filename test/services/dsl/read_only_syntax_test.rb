require "test_helper"

class Dsl::ReadOnlySyntaxTest < ActiveSupport::TestCase
  test "Ruby tokens preserve every byte of complex multiline transforms" do
    ruby = "$array.map { |item| item['price'].to_f }.uniq\n# Café — keep the raw DSL\n"
    tokens = Dsl::ReadOnlySyntax.tokens(ruby, instruction: "ruby")

    assert_equal ruby, tokens.map(&:last).join
    assert_includes tokens, ["variable", "$array"]
    assert_includes tokens, ["function", "map"]
    assert_includes tokens, ["function", "to_f"]
    assert_includes tokens, ["string", "'"]
    assert_includes tokens, ["string", "price"]
    assert tokens.any? { |kind, fragment| kind == "comment" && fragment.include?("Café") }
  end

  test "Ruby strings stay strings even when they contain DSL punctuation" do
    ruby = %q{$array.map { |x| "url=abc;$$META_TITLE$$ #{x}" }}
    tokens = Dsl::ReadOnlySyntax.tokens(ruby, instruction: "ruby")

    assert_equal ruby, tokens.map(&:last).join
    assert_not tokens.any? { |kind, fragment| kind == "library" && fragment.include?("META_TITLE") }
  end

  test "XPath tokens distinguish attributes predicates and literals" do
    xpath = "//div[@class='event'][contains(@data-kind,'Live')]/@href"
    tokens = Dsl::ReadOnlySyntax.tokens(xpath, instruction: "xpath")

    assert_equal xpath, tokens.map(&:last).join
    assert_includes tokens, ["attribute", "@class"]
    assert_includes tokens, ["attribute", "@data-kind"]
    assert_includes tokens, ["attribute", "@href"]
    assert_includes tokens, ["function", "contains"]
    assert_includes tokens, ["string", "'event'"]
  end

  test "navigation/library tokens preserve original formatting and values" do
    raw = %q{ "$$SELF_URL$$/events?q=$array&date=2026" }
    tokens = Dsl::ReadOnlySyntax.tokens(raw, instruction: "url")

    assert_equal raw, tokens.map(&:last).join
    assert_includes tokens, ["string", %q{"$$SELF_URL$$/events?q=$array&date=2026"}]
    assert_equal [["library", "$$META_TITLE$$"]],
      Dsl::ReadOnlySyntax.tokens("$$META_TITLE$$", instruction: "url")
  end

  test "no tokens are created from an empty DSL body" do
    assert_equal [[nil, ""]], Dsl::ReadOnlySyntax.tokens("", instruction: "ruby")
    assert_equal [[nil, ""]], Dsl::ReadOnlySyntax.tokens("", instruction: "xpath")
  end
end
