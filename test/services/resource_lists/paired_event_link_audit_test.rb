require "test_helper"

class ResourceLists::PairedEventLinkAuditTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  EN = "https://example.org/en/day-one"
  FR = "https://example.org/fr/jour-un"

  def html(lang, counterpart: nil, canonical: nil, no_alternate: false)
    self_url = lang == "en" ? EN : FR
    other = lang == "en" ? "fr" : "en"
    counterpart ||= lang == "en" ? FR : EN
    <<~HTML
      <!doctype html><html lang="#{lang}"><head><title>Event</title>
      <link rel="canonical" href="#{canonical || self_url}">
      #{no_alternate ? "" : %(<link rel="alternate" hreflang="#{other}" href="#{counterpart}">)}
      </head><body><nav><a href="/events">Events</a></nav>
      <main><h1>Event</h1><a href="/tickets">Tickets</a></main>
      <footer><a href="/contact">Contact</a></footer></body></html>
    HTML
  end

  def audit(en: html("en"), fr: html("fr"))
    ResourceLists::PairedEventLinkAudit.call(
      urls: { "en" => EN, "fr" => FR }, html_by_language: { "en" => en, "fr" => fr })
  end

  test "reciprocal explicit links confirm an existing pairing" do
    result = audit
    assert_equal "verified_reciprocal_links", result.status, result.reasons.inspect
    assert_empty result.reasons
  end

  test "one-way link does not prove a reciprocal pairing" do
    result = audit(fr: html("fr", no_alternate: true))
    assert_equal "unverified", result.status
  end

  test "explicit contradictory counterpart is a conflict, not an absent link" do
    result = audit(fr: html("fr", counterpart: "https://example.org/en/other"))
    assert_equal "conflict", result.status
    assert_includes result.reasons, "fr:counterpart_mismatch"
  end

  test "challenge response cannot verify the pairing" do
    challenge = '<!doctype html><html><head><title>Pardon Our Interruption</title><meta name="robots" content="noindex"></head><body>We thought you were a bot. Enable cookies and Javascript.</body></html>'
    result = audit(fr: challenge)
    assert_equal "unverified", result.status
    assert_includes result.reasons, "fr:untrusted_page_content"
  end

  test "missing HTML language does not crash and reciprocal metadata can still be evaluated" do
    without_lang = html("fr").sub(' lang="fr"', "")
    result = audit(fr: without_lang)
    assert_equal "verified_reciprocal_links", result.status, result.reasons.inspect
  end

  test "challenge without HTML language remains unverified instead of crashing" do
    challenge = '<!doctype html><html><head><title>Pardon Our Interruption</title><meta name="robots" content="noindex"></head><body>We thought you were a bot. Enable cookies and Javascript.</body></html>'
    result = audit(fr: challenge)
    assert_equal "unverified", result.status
    assert_includes result.reasons, "fr:untrusted_page_content"
  end

  test "wrong canonical prevents false positive" do
    result = audit(fr: html("fr", canonical: "https://example.org/fr/other"))
    assert_equal "unverified", result.status
    assert_includes result.reasons, "fr:canonical_identity_mismatch"
  end

  test "invalid or missing language counterpart is not guessed from title or URL" do
    result = audit(en: html("en", no_alternate: true), fr: html("fr", no_alternate: true))
    assert_equal "unverified", result.status
  end

  test "reciprocal query-bearing URLs are valid evidence and retain event-identifying parameters" do
    en = "https://example.org/event?id=7&lang=en"
    fr = "https://example.org/event?id=7&lang=fr"
    en_html = html("en", counterpart: fr, canonical: en)
      .gsub(EN, en)
    fr_html = html("fr", counterpart: en, canonical: fr)
      .gsub(FR, fr)
    result = ResourceLists::PairedEventLinkAudit.call(
      urls: { "en" => en, "fr" => fr },
      html_by_language: { "en" => en_html, "fr" => fr_html })
    assert_equal "verified_reciprocal_links", result.status, result.reasons.inspect
  end

  test "different event-identifying query parameters cannot verify counterpart" do
    en = "https://example.org/event?id=7&lang=en"
    fr = "https://example.org/event?id=7&lang=fr"
    wrong = "https://example.org/event?id=8&lang=fr"
    en_html = html("en", counterpart: wrong, canonical: en)
    fr_html = html("fr", counterpart: en, canonical: fr)
    result = ResourceLists::PairedEventLinkAudit.call(
      urls: { "en" => en, "fr" => fr }, html_by_language: { "en" => en_html, "fr" => fr_html })
    assert_equal "conflict", result.status
    assert_includes result.reasons, "en:counterpart_mismatch"
  end
  test "unicode publisher alternates match their encoded Event URL without guessing slugs" do
    fr = "https://example.org/fr/chef-d-%C5%93uvre"
    en_html = html("en", counterpart: "https://example.org/fr/chef-d-œuvre")
    fr_html = html("fr", canonical: "https://example.org/fr/chef-d-œuvre").gsub(FR, fr)
    result = ResourceLists::PairedEventLinkAudit.call(urls: { "en" => EN, "fr" => fr },
      html_by_language: { "en" => en_html, "fr" => fr_html })
    assert_equal "verified_reciprocal_links", result.status, result.reasons.inspect
  end

end
