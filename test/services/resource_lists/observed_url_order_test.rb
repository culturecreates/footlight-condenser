# frozen_string_literal: true

require "test_helper"

class ObservedUrlOrderTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  Page = Struct.new(:url)

  def page
    Page.new("https://example.org/en/calendar")
  end

  test "preserves exact original XPath order including duplicate links before Ruby reorder" do
    capture = {}
    html = '<div><a href="/en/b">B</a><a href="/en/a">A</a><a href="/en/b">B again</a></div>'
    runner = Dsl::Core::AlgorithmRunner.new(url: page.url, render_js: false,
      tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { raw_url_order_capture: capture })
    result = runner.run("xpath=//a/@href;ruby=$array.uniq.sort", snapshot_html: html)
    assert_equal ["/en/a", "/en/b"], result

    evidence = ResourceLists::ObservedUrlOrder.capture(raw: capture, webpage: page)
    assert_equal ["/en/b", "/en/a", "/en/b"], capture[:observations].first[:hrefs]
    assert_equal [page.url], evidence.fetch("observations").map { |item| item.fetch("page_url") }
    assert_equal ["https://example.org/en/b", "https://example.org/en/a", "https://example.org/en/b"],
      evidence.fetch("observations").first.fetch("urls")
  end

  test "both languages can be captured in one run with different source pages" do
    raw = { observations: [
      { source_url: "https://example.org/en/calendar", xpath: "//a/@href", hrefs: ["/en/b", "/en/a"] },
      { source_url: "https://example.org/fr/calendar", xpath: "//a/@href", hrefs: ["/fr/a", "/fr/b"] }
    ] }
    evidence = ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    assert_equal 2, evidence.fetch("observations").size
    assert_equal ["https://example.org/en/b", "https://example.org/en/a"],
      evidence.fetch("observations").first.fetch("urls")
    assert_equal ["https://example.org/fr/a", "https://example.org/fr/b"],
      evidence.fetch("observations").last.fetch("urls")
  end

  test "reject ambiguous repeated XPath for same page without changing DSL result" do
    capture = {}
    html = '<div><a href="/en/a">A</a></div>'
    runner = Dsl::Core::AlgorithmRunner.new(url: page.url, render_js: false,
      tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { raw_url_order_capture: capture })
    result = runner.run("xpath=//a/@href;xpath=//a/@href", snapshot_html: html)
    assert_equal ["/en/a", "/en/a"], result
    assert_equal 2, capture.fetch(:observations).size
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: capture, webpage: page)
  end

  test "out-of-scope URLs, missing results and malformed source pages cannot be observations" do
    raw = { observations: [{ source_url: page.url, xpath: "//a/@href", hrefs: ["https://other.example.org/a"] }] }
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    raw[:observations].first[:hrefs] = []
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
    raw[:observations].first[:hrefs] = ["/en/a"]
    raw[:observations].first[:xpath] = "//title"
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
  end

  test "capture overflow cannot be presented as a complete original-order observation" do
    raw = { observations: [{ source_url: page.url, xpath: "//a/@href", hrefs: ["/en/a"] }], overflow: true }
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
  end

  test "runner retains DSL output but marks observation overflow instead of silently truncating evidence" do
    raw = { observations: Array.new(100) { |n| { source_url: "https://example.org/calendar?page=#{n}", xpath: "//a/@href", hrefs: ["/a"] } } }
    runner = Dsl::Core::AlgorithmRunner.new(url: page.url, tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { raw_url_order_capture: raw })
    assert_equal ["/a"], runner.run("xpath=//a/@href", snapshot_html: '<html><a href="/a">A</a></html>')
    assert_equal true, raw[:overflow]
    assert_nil ResourceLists::ObservedUrlOrder.capture(raw: raw, webpage: page)
  end
end
