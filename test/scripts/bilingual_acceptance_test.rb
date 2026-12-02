require "test_helper"
require "open3"
require_relative "../../script/support/bilingual_acceptance/inputs"
require_relative "../../script/support/bilingual_acceptance/graph"
require_relative "../../script/support/bilingual_acceptance/cache"
require_relative "../../script/support/bilingual_acceptance/database"

class BilingualAcceptanceTest < ActiveSupport::TestCase
  SCHEMA = BilingualAcceptance::Graph::SCHEMA
  ROOT = "http://kg.footlight.io/resource/placedesarts-com_example"
  def graph(nodes) = BilingualAcceptance::Graph.new(nodes: nodes, site: "placedesarts-com")
  def event(extra = {}) = { "@id" => ROOT, "@type" => ["#{SCHEMA}Event"], "#{SCHEMA}name" => [{ "@value" => "Concert", "@language" => "fr" }] }.merge(extra)
  def html(language = "fr")
    "<html lang='#{language}'><head><title>Event</title></head><body><nav>Menu</nav><h1>Concert</h1>#{'Content ' * 100}</body></html>"
  end
  def cache_row(status: "200", body: html, marker: "true", uri: "https%3A%2F%2Fexample.org%2Fevent")
    { "uri" => uri, "html" => body, "http_response_code" => status, "scrape_date" => "2026-11-26", "successful_refresh" => marker }
  end

  test "acceptance restore list removes only privileged extension entries" do
    toc = <<~TOC
      ; Archive created at 2026-12-02
      100; 3079 77777 EXTENSION - pg_stat_statements postgres
      101; 0 0 COMMENT - EXTENSION pg_stat_statements postgres
      102; 0 0 COMMENT - EXTENSION plpgsql postgres
      103; 1259 88888 TABLE public websites educa
      104; 0 88888 TABLE DATA public websites educa
      105; 0 0 COMMENT public TABLE websites educa
    TOC
    filtered, required = BilingualAcceptance::Database.filtered_restore_toc(toc)
    assert required
    assert_equal toc.lines.map.with_index { |line, index| index.between?(1, 3) ? ";#{line}" : line }.join, filtered
    unchanged, needed = BilingualAcceptance::Database.filtered_restore_toc("100; 1259 88888 TABLE public websites educa\\n")
    refute needed
    assert_equal "100; 1259 88888 TABLE public websites educa\\n", unchanged
  end

  test "canonical graph comparison is invariant to node ordering and blank-node identifiers" do
    left = graph([event("#{SCHEMA}offers" => [{ "@id" => "_:a" }]), { "@id" => "_:a", "#{SCHEMA}price" => [{ "@value" => "10" }] }])
    right = graph([{ "@id" => "_:different", "#{SCHEMA}price" => [{ "@value" => "10" }] }, event("#{SCHEMA}offers" => [{ "@id" => "_:different" }])])
    assert_equal left.canonical, right.canonical
    assert_equal "PASS", left.compare(right)["status"]
  end

  test "subevents are never counted as root identities and semantic graph changes fail" do
    original = graph([event("#{SCHEMA}subEvent" => [{ "@id" => "#{ROOT}#0" }]), { "@id" => "#{ROOT}#0", "@type" => ["#{SCHEMA}Event"], "#{SCHEMA}startDate" => [{ "@value" => "2027-05-01" }] }])
    changed = graph([event("#{SCHEMA}subEvent" => [{ "@id" => "#{ROOT}#0" }]), { "@id" => "#{ROOT}#0", "@type" => ["#{SCHEMA}Event"], "#{SCHEMA}startDate" => [{ "@value" => "2027-05-02" }] }])
    assert_equal 1, original.roots.size
    delta = original.compare(changed)
    assert_equal "FAIL", delta["status"]
    assert_equal 1, delta["missing_by_predicate"]["#{SCHEMA}startDate"]
    assert_equal 1, delta["extra_by_predicate"]["#{SCHEMA}startDate"]
  end

  test "language tags and price currency are substantive RDF evidence" do
    original = graph([event("#{SCHEMA}priceCurrency" => [{ "@value" => "CAD" }])])
    changed = graph([event("#{SCHEMA}name" => [{ "@value" => "Concert", "@language" => "en" }], "#{SCHEMA}priceCurrency" => [{ "@value" => "USD" }])])
    delta = original.compare(changed)
    assert_equal "FAIL", delta["status"]
    assert_equal 2, delta["missing"].size
  end

  test "remote contexts are refused before graph parsing can fetch them" do
    assert_raises(ArgumentError) { graph([event("@context" => "https://example.org/schema")]) }
  end

  test "retained historical HTML preserves latest 404 separately from usability" do
    record = cache_row(status: "404")
    cache = BilingualAcceptance::Cache.new(rows: [record])
    result = cache.lookup("https://example.org/event")
    assert_equal "PASS", result["status"]
    assert_equal 404, result["latest_http_status"]
    assert_equal "retained_last_good_after_404", result["classification"]
    assert_equal "INCONCLUSIVE", BilingualAcceptance::Cache.new(rows: [cache_row(status: "404", body: "")]).lookup("https://example.org/event")["status"]
    assert_equal "INCONCLUSIVE", BilingualAcceptance::Cache.new(rows: [cache_row(status: "404", marker: "f")]).lookup("https://example.org/event")["status"]
  end

  test "missing cache stays inconclusive and www aliases are not guessed" do
    cache = BilingualAcceptance::Cache.new(rows: [cache_row])
    result = cache.lookup("https://www.example.org/event")
    assert_equal "INCONCLUSIVE", result["status"]
    assert_equal "no_cache_row", result["classification"]
    refute result.key?("dates")
  end

  test "wrong-language HTML cannot be counted as FR coverage" do
    cache = BilingualAcceptance::Cache.new(rows: [cache_row(body: html("en"))])
    data = graph([event("#{SCHEMA}url" => [{ "@value" => "https://example.org/event" }])])
    row = cache.account(data).first
    assert_equal "INCONCLUSIVE", row.dig("languages", "fr", "status")
    assert_equal "wrong_document_language", row.dig("languages", "fr", "classification")
    assert_equal "INCONCLUSIVE", row.dig("independent_fingerprint", "status")
  end

  test "network guard blocks conventional HTTP DNS and process seams before executing them" do
    guard = Rails.root.join("script/support/bilingual_acceptance/network_guard.rb").to_s
    program = <<~'CODE'
      require "json"
      BilingualAcceptance::NetworkGuard.install!
      actions = [-> { Net::HTTP.get(URI("http://example.invalid")) }, -> { Socket.getaddrinfo("example.invalid",80) }, -> { system("false") }, -> { IO.popen("false") }]
      actions.each { |action| begin; action.call; rescue BilingualAcceptance::NetworkGuard::Blocked; end }
      puts JSON.generate(BilingualAcceptance::NetworkGuard.attempts)
    CODE
    out, err, status = Open3.capture3(RbConfig.ruby, "-r", guard, "-e", program)
    assert status.success?, err
    attempts = JSON.parse(out)
    assert_includes %w[http tcp], attempts.first
    assert_equal ["dns", "subprocess", "subprocess"], attempts.drop(1)
  end
  test "only declared own-language URL can supply a cache alias" do
    body = html.sub("</head>", '<link rel="alternate" hreflang="fr-ca" href="https://www.example.org/event"></head>')
    cache = BilingualAcceptance::Cache.new(rows: [cache_row(body: body)])
    assert_equal "PASS", cache.lookup("https://www.example.org/event")["status"]
    assert_equal "no_cache_row", cache.lookup("https://www.example.org/different")["classification"]
    other = html.sub("</head>", '<link rel="alternate" hreflang="en-ca" href="https://www.example.org/event"></head>')
    assert_equal "no_cache_row", BilingualAcceptance::Cache.new(rows: [cache_row(body: other)]).lookup("https://www.example.org/event")["classification"]
  end

  test "a different host cannot claim a same-path cache alias" do
    body = html.sub("</head>", '<link rel="alternate" hreflang="fr-ca" href="https://unrelated.example/event"></head>')
    assert_equal "no_cache_row", BilingualAcceptance::Cache.new(rows: [cache_row(body: body)]).lookup("https://unrelated.example/event")["classification"]
  end

end
