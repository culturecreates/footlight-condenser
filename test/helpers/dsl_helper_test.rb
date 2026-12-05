require "test_helper"

class DslHelperTest < ActionView::TestCase
  test "read-only Source highlighting keeps the exact DSL with visible word tokens" do
    dsl = "xpath=//a[@class='event']/@href;ruby=$array.map { |row| row['price'] }.uniq;$$META_TITLE$$"
    rendered = highlighted_dsl(dsl)

    assert_equal dsl, Nokogiri::HTML.fragment(rendered).text
    assert_includes rendered, "dsl-instruction--extraction"
    assert_includes rendered, "dsl-instruction--ruby-a"
    assert_includes rendered, "dsl-instruction--library"
    assert_includes rendered, "dsl-token--attribute"
    assert_includes rendered, "dsl-token--variable"
    assert_includes rendered, "dsl-token--function"
    assert_includes rendered, "dsl-token--string"
  end

  test "read-only Source highlighting escapes arbitrary DSL content as text" do
    dsl = %q{ruby=$array.map { |x| "<script>alert('oops')</script> & " + x }}
    rendered = highlighted_dsl(dsl)

    assert_equal dsl, Nokogiri::HTML.fragment(rendered).text
    assert_not_includes rendered, "<script>"
    assert_includes rendered, "&lt;script&gt;"
  end

  test "highlighted Source text preserves blank lines semicolons and UTF-8" do
    dsl = "ruby=\n # Événement\n $array;\nxpath=//div[@class='été'];\n"
    assert_equal dsl, Nokogiri::HTML.fragment(highlighted_dsl(dsl)).text
  end
end
