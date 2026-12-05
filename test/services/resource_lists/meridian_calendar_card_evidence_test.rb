require "test_helper"

class ResourceLists::MeridianCalendarCardEvidenceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def html(language: "en", page: 0, node_id: 2811, url: "/en/a-christmas-carol")
    path = language == "en" ? "/en/events" : "/fr/evenements"
    <<~HTML
      <!doctype html><html lang="#{language}"><head><title>Events</title></head>
      <body><header><nav><a href="/#{language}">Home</a></nav></header>
      <main><article class="theatre-listing-teaser">
      <a href="#{url}" rel="bookmark"><h2 id="node-#{node_id}-title">Show</h2></a>
      </article>
      <section class="featured"><article class="theatre-listing-teaser">
      <a href="#{url}" rel="bookmark"><h2 id="featured-node-#{node_id}-title">Featured</h2></a>
      </article></section>
      <nav class="pager"><a href="#{path}?page=#{page}" aria-current="page">#{page + 1}</a>
      <a href="#{path}?page=2">Last</a></nav></main>
      <footer><a href="/contact">Contact</a></footer></body></html>
    HTML
  end

  test "extracts actual Drupal node from main card but not featured duplicate" do
    result = ResourceLists::MeridianCalendarCardEvidence.call(html: html, language: "en")
    assert_equal "observed", result[:status], result[:errors].inspect
    assert_equal 0, result[:page_number]
    assert_equal [{ node_id: "2811", key: "drupal-node:2811",
      url: "https://meridiancentrepointe.com/en/a-christmas-carol" }], result[:event_cards]
    assert_equal 1, result[:featured_cards_ignored]
  end

  test "different translated slugs can share one node key" do
    en = ResourceLists::MeridianCalendarCardEvidence.call(html: html, language: "en")
    fr = ResourceLists::MeridianCalendarCardEvidence.call(
      html: html(language: "fr", url: "/fr/un-conte-de-noel"), language: "fr")
    assert_equal "observed", fr[:status], fr[:errors].inspect
    assert_equal en[:event_cards].first[:node_id], fr[:event_cards].first[:node_id]
    refute_equal en[:event_cards].first[:url], fr[:event_cards].first[:url]
  end

  test "rejects conflicting event keys mapped to the same URL" do
    document = html.sub("</main>", <<~HTML + "</main>")
      <article class="theatre-listing-teaser"><a href="/en/a-christmas-carol" rel="bookmark">
      <h2 id="node-2812-title">Different ID</h2></a></article>
    HTML
    result = ResourceLists::MeridianCalendarCardEvidence.call(html: document, language: "en")
    assert_equal "blocked", result[:status]
    assert result[:errors].any? { |message| message.start_with?("conflicting_nodes_for_url") }
  end

  test "missing active pagination is unverified" do
    result = ResourceLists::MeridianCalendarCardEvidence.call(
      html: html.gsub('aria-current="page"', ""), language: "en")
    assert_equal "blocked", result[:status]
    assert_includes result[:errors], "missing_or_ambiguous_active_page"
  end
end
