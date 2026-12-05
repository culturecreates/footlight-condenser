# frozen_string_literal: true

require "test_helper"

class ResourceListShortcutsTest < ActiveSupport::TestCase
  URL = "https://www.example.org/fr/spectacles".freeze
  HTML = <<~HTML.freeze
    <html><head><base href="https://www.example.org/"></head><body>
      <a class="show" href="/events/z">Z</a>
      <a class="show" href="events/a">A</a>
      <a class="show" href="/events/z">Z duplicate</a>
      <a class="show" href="https://www.example.org/events/b">B</a>
    </body></html>
  HTML

  def runner(options = {})
    Dsl::Core::AlgorithmRunner.new(
      url: URL, render_js: false, scrape_options: options, tracer: Dsl::Tracing::NullTracer.new
    )
  end

  test "url_xpath resolves relative URLs, retains website order and first duplicate" do
    actual = runner.run("url_xpath=//a[@class='show']/@href", snapshot_html: HTML)
    assert_equal %w[
      https://www.example.org/events/z
      https://www.example.org/events/a
      https://www.example.org/events/b
    ], actual
  end

  test "url_xpath remains composable with ruby filtering" do
    actual = runner.run(
      'url_xpath=//a[@class="show"]/@href;ruby=$array.reject { |u| u.end_with?("/a") }',
      snapshot_html: HTML
    )
    assert_equal ["https://www.example.org/events/z", "https://www.example.org/events/b"], actual
  end

  test "resource list URL dependency and generated identities keep order" do
    urls = ["https://www.example.org/fr/events/z", "https://www.example.org/fr/events/a"]
    actual = runner(seedurl: "example-org", rl_urls: urls).run('%%RL-URL%%;uri="footlight"')
    assert_equal ["footlight:example-org_z", "footlight:example-org_a"], actual
    assert_equal ["https://www.example.org/fr/events/z", "https://www.example.org/fr/events/a"], urls
  end

  test "resource list identity key may be supplied for established bilingual identities" do
    urls = ["https://www.example.org/en/events/hello", "https://www.example.org/fr/events/bonjour"]
    actual = runner(seedurl: "example-org", rl_urls: urls, rl_identity_keys: %w[stable1 stable1])
      .run('%%RL-URL%%;uri="footlight"')
    assert_equal %w[footlight:example-org_stable1 footlight:example-org_stable1], actual
  end

  test "resource list URI dependency fails closed when URL context is missing" do
    actual = runner(seedurl: "example-org").run('%%RL-URL%%;uri="footlight"')
    assert_equal "abort_update", actual.first
    assert_match(/unavailable/, actual.last.fetch(:error))
  end

  test "url_xpath refuses non-http links rather than silently importing them" do
    actual = runner.run('url_xpath=//a/@href', snapshot_html: '<a href="javascript:alert(1)">Bad</a>')
    assert_equal "abort_update", actual.first
    assert_match(/Non-HTTP/, actual.last.fetch(:error))
  end
  test "encoded non ASCII Event slugs preserve their established URI bytes" do
    urls = ["https://www.example.org/events/chef-d-%C5%93uvre", "https://www.example.org/events/%C3%89v%C3%A9nement"]
    actual = runner(seedurl: "example-org", rl_urls: urls).run('%%RL-URL%%;uri="footlight"')
    assert_equal ["footlight:example-org_chef-d-%C5%93uvre", "footlight:example-org_%C3%89v%C3%A9nement"], actual
    %w[bad% bad%xy bad%2].each do |key|
      result = runner(seedurl: "example-org", rl_urls: [urls.first], rl_identity_keys: [key]).run('%%RL-URL%%;uri="footlight"')
      assert_equal "abort_update", result.first
    end
  end

  test "Cogeco leading hyphen slug is preserved and malformed key bytes remain rejected" do
    url = "https://www.amphitheatrecogeco.com/en/shows/-rencontre-brel-brassens-et-ferre"
    assert_equal ["footlight:amphitheatrecogeco-com_-rencontre-brel-brassens-et-ferre"],
      runner(seedurl: "amphitheatrecogeco-com", rl_urls: [url]).run('%%RL-URL%%;uri="footlight"')
    ["", ".", "..", "-bad%xy", "-bad/key"].each do |key|
      result = runner(seedurl: "example-org", rl_urls: [url], rl_identity_keys: [key]).run('%%RL-URL%%;uri="footlight"')
      assert_equal "abort_update", result.first
    end
  end

end
