require "test_helper"

class ResourceLists::PlaceDesArtsRecipeTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def execute(algorithm, html)
    Dsl::Core::AlgorithmRunner.new(url: "https://www.placedesarts.com/en/event/translated-title", render_js: false,
      tracer: Dsl::Tracing::NullTracer.new).run(algorithm, snapshot_html: html)
  end

  test "English sitemap URIs use declared French counterparts and retain English-only entries" do
    xml = <<~XML
      <urlset xmlns:xhtml="http://www.w3.org/1999/xhtml">
        <url><loc>https://www.placedesarts.com/en/event/translated-title</loc>
          <xhtml:link hreflang="fr-ca" href="https://www.placedesarts.com/evenement/titre-francais"/>
        </url>
        <url><loc>https://www.placedesarts.com/en/event/english-only</loc></url>
      </urlset>
    XML
    assert_equal ["footlight:placedesarts-com_titre-francais", "footlight:placedesarts-com_english-only"],
      execute(ResourceLists::PlaceDesArtsRecipe::ENGLISH_URI_DSL, xml)
  end

  test "Dates stay within complete performance rows and exclude recommendations and empty templates" do
    html = <<~HTML
      <span class="hour">20h00</span><h6>Other show in 2027</h6>
      <div class="sb-performance__infos"><p><span class="hour">20h00</span></p>
        <h6 class="sb-performance__date">Samedi 27 mars 2027</h6></div>
      <div class="sb-performance__infos"><p><span class="hour"></span></p><h6 class="sb-performance__date"></h6></div>
    HTML
    assert_equal ["Samedi 27 mars 2027, 20h00"], execute(ResourceLists::PlaceDesArtsRecipe::DATES_DSL, html)
    english = html.sub("Samedi 27 mars 2027", "Saturday March 27, 2027").sub('<span class="hour">20h00</span></p>', '<span class="hour">8:00 p.m.</span></p>')
    assert_equal ["Saturday March 27, 2027, 8:00 p.m."], execute(ResourceLists::PlaceDesArtsRecipe::DATES_DSL, english)
  end

  test "a partial row aborts rather than becoming no-Dates evidence" do
    result = execute(ResourceLists::PlaceDesArtsRecipe::DATES_DSL,
      '<div class="sb-performance__infos"><span class="hour">20h00</span></div>')
    assert_equal "abort_update", result.first
  end
  test "class tokens node order and dates after 2027 preserve the complete row" do
    html = <<~HTML
      <h6>Abonnement saison 2029</h6><span class="hour">10:00 a.m.</span>
      <div class="extra sb-performance__infos"><h6 class="extra sb-performance__date">Monday January 1, 2029</h6>
        <span class="hour extra">8:00 p.m.</span></div>
    HTML
    assert_equal ["Monday January 1, 2029, 8:00 p.m."], execute(ResourceLists::PlaceDesArtsRecipe::DATES_DSL, html)
  end

  test "ambiguous rows abort without silently choosing one performance time" do
    html = '<div class="sb-performance__infos"><h6 class="sb-performance__date">Monday January 1, 2029</h6><span class="hour">8:00 p.m.</span><span class="hour">9:00 p.m.</span></div>'
    assert_equal "abort_update", execute(ResourceLists::PlaceDesArtsRecipe::DATES_DSL, html).first
  end

  test "historical performance rows cannot be replaced by recommendation dates in a newer year" do
    html = <<~HTML
      <div class="sb-performance__infos"><span class="hour">10:00 a.m.</span><h6 class="sb-performance__date">Saturday May 24, 2025</h6></div>
      <section class="recommendations"><span class="hour">1:30 p.m.</span><h6 class="sb-performance__date">Thursday December 10, 2026</h6></section>
    HTML
    assert_equal ["Saturday May 24, 2025, 10:00 a.m."], execute(ResourceLists::PlaceDesArtsRecipe::DATES_DSL, html)
  end

end
