require "test_helper"

class ResourceLists::CogecoSnapshotValidationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def html(lang: "fr", active: 1, image: "/media/show-one.jpg", slug: "/spectacles/un-spectacle")
    <<~HTML
      <!doctype html><html lang="#{lang}"><head><title>Programmation | Cogeco</title></head>
      <body><header><nav><a href="/">Accueil</a></nav></header><main>
      <ul><li class="listingShows_wrapper">
        <div class="listingShows_imgWrapper"><img src="#{image}"></div>
        <h3 class="listingShows_title"><a href="#{slug}">Un spectacle</a></h3>
      </li></ul>
      <div class="pagination"><a href="?p=#{active}" aria-current="page">#{active}</a>
      <a href="?p=2">2</a></div></main>
      <footer><a href="/contact">Contact</a></footer></body></html>
    HTML
  end

  test "captures one card and its local image key when active page matches" do
    result = ResourceLists::CogecoSnapshotValidation.call(language: "fr", page: 1, html: html)
    assert_equal "observed", result[:status], result[:problems].inspect
    assert_equal [{ key: "/media/show-one.jpg",
      url: "https://www.amphitheatrecogeco.com/spectacles/un-spectacle" }], result[:cards]
  end

  test "same image pairs translated URL independently of page and order" do
    en = ResourceLists::CogecoSnapshotValidation.call(language: "en", page: 3,
      html: html(lang: "en", active: 3, slug: "/en/shows/a-show"))
    fr = ResourceLists::CogecoSnapshotValidation.call(language: "fr", page: 1, html: html)
    result = ResourceLists::KeyedCalendarAlignment.call(streams: { en: en[:cards], fr: fr[:cards] })
    assert result.complete?, result.errors.inspect
    assert_equal "https://www.amphitheatrecogeco.com/en/shows/a-show", result.pairs.first.urls["en"]
    assert_equal "https://www.amphitheatrecogeco.com/spectacles/un-spectacle", result.pairs.first.urls["fr"]
  end

  test "active page mismatch fails closed" do
    result = ResourceLists::CogecoSnapshotValidation.call(language: "fr", page: 3, html: html(active: 2))
    assert_equal "unverified", result[:status]
    assert_includes result[:problems], "active_page_unverified"
  end

  test "missing active pager proof fails closed" do
    result = ResourceLists::CogecoSnapshotValidation.call(language: "fr", page: 1,
      html: html.gsub('aria-current="page"', ""))
    assert_equal "unverified", result[:status]
  end

  test "card missing image key cannot create a partial success" do
    result = ResourceLists::CogecoSnapshotValidation.call(language: "fr", page: 1,
      html: html.gsub('<img src="/media/show-one.jpg">', ""))
    assert_equal "unverified", result[:status]
    assert result[:problems].any? { |message| message.include?("key_count=0") }
  end

  test "antibot interstitial cannot produce an observed empty calendar" do
    challenge = '<!doctype html><html><head><title>Pardon Our Interruption</title><meta name="robots" content="noindex"></head><body>We thought you were a bot. Please enable cookies and JavaScript to continue.</body></html>'
    result = ResourceLists::CogecoSnapshotValidation.call(language: "fr", page: 1, html: challenge)
    assert_equal "unverified", result[:status]
    assert_includes result[:problems], "page_content_rejected"
  end
end
