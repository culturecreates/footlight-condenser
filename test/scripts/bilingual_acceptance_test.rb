require "test_helper"
require "open3"
require "tempfile"
require_relative "../../script/support/bilingual_acceptance/inputs"
require_relative "../../script/support/bilingual_acceptance/graph"
require_relative "../../script/support/bilingual_acceptance/cache"
require_relative "../../script/support/bilingual_acceptance/database"
require_relative "../../script/support/bilingual_acceptance/primary_key_audit"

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

  test "image lifecycle cohort requires identical independent and replayed XML keys" do
    en_a, fr_a = "https://www.placedesarts.com/en/event/a", "https://www.placedesarts.com/evenement/a"
    en_b, fr_b = "https://www.placedesarts.com/en/event/b", "https://www.placedesarts.com/evenement/b"
    independent = [
      { "en" => en_a, "fr" => fr_a, "key" => "image-set:stable" },
      { "en" => en_b, "fr" => fr_b, "key" => "image-set:changed" }
    ]
    replay = [
      { "en" => en_a, "fr" => fr_a, "key" => "image-set:stable" },
      { "en" => en_b, "fr" => fr_b, "key" => "image-set:other" }
    ]
    agreement = BilingualAcceptance::PrimaryKeyAudit.replay_agreement(
      independent_pairs: independent, replay_pairs: replay)
    assert_equal [independent.first], agreement.fetch("agreed")
    assert_equal [independent.last.merge("replay_key" => "image-set:other")], agreement.fetch("not_reproduced")
    assert_equal 1, agreement.fetch("agreed").size
    assert_equal 1, agreement.fetch("not_reproduced").size
    missing = BilingualAcceptance::PrimaryKeyAudit.replay_agreement(independent_pairs: independent, replay_pairs: [])
    assert_empty missing.fetch("agreed")
    assert_equal 2, missing.fetch("not_reproduced").size
    assert missing.fetch("not_reproduced").all? { |row| row["replay_key"].nil? }
  end

  test "independent image evidence file pairs by images without consulting expected mappings" do
    en = "https://www.placedesarts.com/en/event/swan-lake"
    fr = "https://www.placedesarts.com/evenement/lac-des-cygnes"
    evidence = { "version" => 1, "source" => "test immutable XML", "records" => {
      "en" => [{ "url" => en, "images" => ["https://cdn.placedesarts.com/a.jpg"] }],
      "fr" => [{ "url" => fr, "images" => ["https://cdn.placedesarts.com/a.jpg"] }] } }
    Tempfile.create(["pda-evidence", ".json"]) do |file|
      file.write(JSON.generate(evidence))
      file.flush
      audit = BilingualAcceptance::PrimaryKeyAudit.from_evidence(path: file.path,
        oracle: [{ "english_url" => en, "french_url" => fr }])
      assert_equal "PASS", audit.fetch("status")
      assert_equal 1, audit.fetch("unique_pairs")
      assert_equal 1, audit.fetch("oracle_checked")
      assert_equal Digest::SHA256.file(file.path).hexdigest, audit.fetch("evidence_sha256")
      evidence["records"]["fr"].first["images"] = ["https://cdn.placedesarts.com/other.jpg"]
      File.write(file.path, JSON.generate(evidence))
      mismatch = BilingualAcceptance::PrimaryKeyAudit.from_evidence(path: file.path,
        oracle: [{ "english_url" => en, "french_url" => fr }])
      assert_equal "INCONCLUSIVE", mismatch.fetch("status")
      assert_equal 0, mismatch.fetch("unique_pairs")
    end
  end

  test "primary key audit reads namespaced PdA sitemap images without trusting order or lastmod" do
    xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">
        <url><loc>https://www.placedesarts.com/en/event/translated-b</loc><lastmod>2026-11-02</lastmod>
          <image:image><image:loc>https://cdn.placedesarts.com/b.jpg</image:loc></image:image></url>
        <url><loc>https://www.placedesarts.com/en/event/translated-a</loc><lastmod>2026-11-03</lastmod>
          <image:image><image:loc>https://cdn.placedesarts.com/a.jpg</image:loc></image:image></url>
        <url><loc>https://www.placedesarts.com/evenement/fr-a</loc><lastmod>2025-01-01</lastmod>
          <image:image><image:loc>https://cdn.placedesarts.com/a.jpg</image:loc></image:image></url>
        <url><loc>https://www.placedesarts.com/evenement/fr-b</loc><lastmod>2025-01-02</lastmod>
          <image:image><image:loc>https://cdn.placedesarts.com/b.jpg</image:loc></image:image></url>
      </urlset>
    XML
    oracle = [
      { "english_url" => "https://www.placedesarts.com/en/event/translated-a", "french_url" => "https://www.placedesarts.com/evenement/fr-a" },
      { "english_url" => "https://www.placedesarts.com/en/event/translated-b", "french_url" => "https://www.placedesarts.com/evenement/fr-b" }
    ]
    audit = BilingualAcceptance::PrimaryKeyAudit.from_xml(documents: [{ "html" => xml }], oracle: oracle)
    assert_equal "PASS", audit.fetch("status")
    assert_equal 2, audit.fetch("unique_pairs")
    assert_equal 2, audit.fetch("oracle_checked")
    assert_equal 0, audit.fetch("oracle_wrong")
    assert_equal "diagnostic_only_no_rdf_assignment", audit.fetch("authorization")
  end

  test "primary key audit refuses ambiguous images and ignores missing image keys" do
    key = BilingualAcceptance::PrimaryKeyAudit.image_key(["https://cdn.placedesarts.com/shared.jpg"])
    records = {
      "en" => [{ "url" => "https://www.placedesarts.com/en/event/a", "key" => key },
        { "url" => "https://www.placedesarts.com/en/event/b", "key" => key },
        { "url" => "https://www.placedesarts.com/en/event/c", "key" => "" }],
      "fr" => [{ "url" => "https://www.placedesarts.com/evenement/a", "key" => key }]
    }
    audit = BilingualAcceptance::PrimaryKeyAudit.call(records: records)
    assert_equal "INCONCLUSIVE", audit.fetch("status")
    assert_equal 0, audit.fetch("unique_pairs")
    assert_equal 1, audit.fetch("ambiguous_image_groups")
    assert_equal 1, audit.dig("no_image_key", "en")
  end

  test "primary key audit detects disagreement with independent expected pairing" do
    key = BilingualAcceptance::PrimaryKeyAudit.image_key(["https://cdn.placedesarts.com/a.jpg"])
    en = "https://www.placedesarts.com/en/event/a"
    fr = "https://www.placedesarts.com/evenement/a"
    audit = BilingualAcceptance::PrimaryKeyAudit.call(records: {
      "en" => [{ "url" => en, "key" => key }], "fr" => [{ "url" => fr, "key" => key }]
    }, oracle: [{ "english_url" => en, "french_url" => "https://www.placedesarts.com/evenement/other" }])
    assert_equal "FAIL", audit.fetch("status")
    assert_equal 1, audit.fetch("oracle_wrong")
  end

  test "conflicting image keys for a repeated Event URL never create an automatic pair" do
    a = BilingualAcceptance::PrimaryKeyAudit.image_key(["https://cdn.placedesarts.com/a.jpg"])
    b = BilingualAcceptance::PrimaryKeyAudit.image_key(["https://cdn.placedesarts.com/b.jpg"])
    en = "https://www.placedesarts.com/en/event/a"
    fr = "https://www.placedesarts.com/evenement/a"
    result = BilingualAcceptance::PrimaryKeyAudit.call(records: {
      "en" => [{ "url" => en, "key" => a }, { "url" => en, "key" => b }],
      "fr" => [{ "url" => fr, "key" => a }]
    })
    assert_equal 0, result.fetch("unique_pairs")
    assert_equal 1, result.dig("conflicting_duplicate_url", "en")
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

  test "executor extension bootstrap requires an explicitly admitted owned superuser database" do
    database = BilingualAcceptance::Database.allocate
    database.instance_variable_set(:@original, "footlight_condenser_acceptance_bootstrap_original")
    database.instance_variable_set(:@host, "127.0.0.1")
    database.instance_variable_set(:@evidence, { "transport" => "explicit_isolated_executor_loopback", "socket_plan_gate" => "INCONCLUSIVE" })
    connection = mock
    connection.expects(:exec).with(regexp_matches(/SELECT r.rolsuper/)).returns([
      { "rolsuper" => "t", "owner" => Etc.getpwuid.name, "role" => Etc.getpwuid.name }])
    connection.expects(:exec).with("CREATE EXTENSION IF NOT EXISTS pg_stat_statements WITH SCHEMA public")
    database.expects(:with_connection).with(database.original).yields(connection)
    database.send(:bootstrap_statistics_extension!, database.original)
    assert_equal "INCONCLUSIVE", database.evidence["socket_plan_gate"]
    assert_raises(ArgumentError) { database.send(:bootstrap_statistics_extension!, "existing_development") }
  end

  test "executor extension bootstrap rejects nonprivileged or foreign-owned databases" do
    [{ "rolsuper" => "f", "owner" => Etc.getpwuid.name }, { "rolsuper" => "t", "owner" => "another" }].each do |row|
      database = BilingualAcceptance::Database.allocate
      database.instance_variable_set(:@original, "footlight_condenser_acceptance_bootstrap_original")
      database.instance_variable_set(:@host, "127.0.0.1")
      database.instance_variable_set(:@evidence, { "transport" => "explicit_isolated_executor_loopback" })
      connection = mock
      connection.expects(:exec).with(regexp_matches(/SELECT r.rolsuper/)).returns([row.merge("role" => Etc.getpwuid.name)])
      database.expects(:with_connection).with(database.original).yields(connection)
      assert_raises(ArgumentError) { database.send(:bootstrap_statistics_extension!, database.original) }
    end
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
