# frozen_string_literal: true

require "test_helper"

class ObservedUrlOrderTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  Page = Struct.new(:url)

  def page
    Page.new("https://example.org/en/calendar")
  end

  test "captures original ordered URLs with duplicates and accepts relative hrefs" do
    raw = { candidate_count: 1, source_url: page.url,
      xpath: "//div[@class='event']//a/@href", hrefs: ["/en/b", "/en/a", "/en/b"] }
    observed = ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    assert_equal %w[https://example.org/en/b https://example.org/en/a https://example.org/en/b], observed.fetch("urls")
    assert_equal 1, observed["version"]
    assert_equal page.url, observed["page_url"]
    assert_equal raw[:xpath], observed["xpath"]
  end

  test "ambiguous or unrelated xpath evidence must not claim native ordering" do
    raw = { candidate_count: 2, source_url: page.url, xpath: "//a/@href", hrefs: ["/en/a"] }
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    raw[:candidate_count] = 1
    raw[:source_url] = "https://example.org/fr/calendar"
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    raw[:source_url] = page.url
    raw[:xpath] = "//title"
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    raw[:xpath] = "//a/@href"
    raw[:hrefs] = ["http://attacker.example.org/en/a"]
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
  end

  test "DSL records source-page xpath sequence before ruby reorder without changing DSL result" do
    capture = {}
    html = '<div><a href="/en/b">B</a><a href="/en/a">A</a></div>'
    runner = Dsl::Core::AlgorithmRunner.new(url: page.url,
      render_js: false, tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { raw_url_order_capture: capture })
    result = runner.run("xpath=//a/@href;ruby=$array.reverse", snapshot_html: html)
    assert_equal ["/en/a", "/en/b"], result
    assert_equal ["/en/b", "/en/a"], capture[:hrefs]
    assert_equal 1, capture[:candidate_count]
    assert_equal page.url, capture[:source_url]
  end

  test "two matching href xpath steps on own page are ambiguous" do
    capture = {}
    html = '<div><a href="/en/a">A</a></div>'
    runner = Dsl::Core::AlgorithmRunner.new(url: page.url,
      render_js: false, tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { raw_url_order_capture: capture })
    runner.run("xpath=//a/@href;xpath=//a/@href", snapshot_html: html)
    assert_equal 2, capture[:candidate_count]
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: capture, webpage: page)
  end
end
