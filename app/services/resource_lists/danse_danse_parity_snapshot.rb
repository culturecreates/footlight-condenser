# frozen_string_literal: true

require "digest"
require "json"

module ResourceLists
  # Stable, source-neutral evidence for Danse Danse QA parity. JSON lives in
  # local tmp/; never commit a real-site export. No database writes or fetching.
  class DanseDanseParitySnapshot
    VERSION = 1

    def self.capture(website:)
      pages = website.webpages.includes(:rdfs_class, statements: { source: :property }).order(:id).to_a
      sources = website.sources.includes(property: :rdfs_class).order(:id).to_a
      {
        "version" => VERSION, "seedurl" => website.seedurl,
        "website" => website.attributes.slice("name", "graph_name", "default_language",
          "pairing_verification_mode", "resource_list_refresh_plan", "auto_pair_events",
          "exclude_past_events"),
        "sources" => sources.map do |source|
          {
            "id" => source.id, "language" => source.language,
            "attributes" => source.attributes.except("id", "website_id", "property_id", "created_at", "updated_at"),
            "property_ref" => source.property_id,
            "property_attributes" => source.property.attributes.except("id", "rdfs_class_id", "created_at", "updated_at"),
            "selected" => source.selected?, "render_js" => source.render_js?,
            "property" => source.property.label, "class" => source.property.rdfs_class.name,
            # Private local snapshot intentionally retains DSL for replay;
            # algorithms may contain credentials and must never be published.
            "algorithm_sha256" => Digest::SHA256.hexdigest(source.algorithm_value.to_s),
            "algorithm" => source.algorithm_value
          }
        end.sort_by { |row| row.fetch("id") },
        "webpages" => pages.map do |page|
          {
            "id" => page.id, "url" => page.url, "language" => page.language,
            "attributes" => page.attributes.except("id", "website_id", "rdfs_class_id",
              "jsonld_output_id", "discovery_target_website_id", "created_at", "updated_at"),
            "has_external_refs" => page.discovery_target_website_id.present?,
            "jsonld_output" => page.jsonld_output&.attributes&.slice("name", "frame"),
            "class" => page.rdfs_class.name, "rdf_uri" => page.rdf_uri,
            "statements" => page.statements.map do |statement|
              {
                "id" => statement.id, "source_id" => statement.source_id,
                "attributes" => statement.attributes.except("id", "webpage_id", "source_id", "created_at", "updated_at"),
                "property" => statement.source.property.label,
                "selected_individual" => statement.selected_individual?,
                "manual" => statement.manual?, "status" => statement.status,
                # Local JSON retains actual statement output so lost values,
                # changed types and ordering can be detected, not just counts.
                "cache" => statement.cache
              }
            end.sort_by { |row| [row.fetch("source_id"), row.fetch("id")] }
          }
        end.sort_by { |row| [row.fetch("class"), row.fetch("language").to_s, row.fetch("url")] }
      }
    end

    # The clone hashes *the original full URI*, rather than simply replacing
    # dansedanse-ca with dansedansetest-ca. Preserve shared FR/EN identities.
    def self.assert_cloned_existing_pages!(original:, qa:, qa_seedurl:)
      fail "Not the expected baseline" unless original.fetch("version") == VERSION &&
        original.fetch("seedurl") == "dansedanse-ca" && qa.fetch("version") == VERSION &&
        qa.fetch("seedurl") == qa_seedurl
      by_url = qa.fetch("webpages").index_by { |row| row.fetch("url") }
      original.fetch("webpages").each do |before|
        after = by_url.fetch(before.fetch("url")) { fail "Lost original webpage #{before.fetch('url')}" }
        expected = Websites::CreateTestCopy.test_uri(before.fetch("rdf_uri"), seedurl: qa_seedurl)
        fail "Changed RDF identity for #{before.fetch('url')}" unless after.fetch("rdf_uri") == expected
        fail "Changed language/class for #{before.fetch('url')}" unless
          before.values_at("language", "class") == after.values_at("language", "class")
      end
      true
    end

    # Map original Source IDs with the real cloning result; QA Source IDs are
    # database-generated and cannot be compared literally to the originals.
    def self.assert_cloned_original!(original:, qa:, copy_result:)
      fail "Not an original Danse Danse snapshot" unless original.fetch("seedurl") == "dansedanse-ca" &&
        original.fetch("version") == VERSION && qa.fetch("version") == VERSION
      by_pages = qa.fetch("webpages").index_by { |row| row.fetch("id") }
      original.fetch("webpages").each do |page|
        cloned = by_pages.fetch(copy_result.webpage_map.fetch(page.fetch("id"))) do
          fail "Lost original Webpage #{page.fetch('id')}"
        end
        expected_uri = copy_result.rdf_uri_map.fetch(page.fetch("rdf_uri"))
        expected_url = page.fetch("url") == page.fetch("rdf_uri") ? expected_uri : page.fetch("url")
        fail "Changed cloned Webpage URL/RDF identity #{page.fetch('id')}" unless
          cloned.fetch("url") == expected_url && cloned.fetch("rdf_uri") == expected_uri
        fail "Changed cloned Webpage language/class #{page.fetch('id')}" unless
          cloned.values_at("language", "class") == page.values_at("language", "class")
      end
      by_id = qa.fetch("sources").index_by { |row| row.fetch("id") }
      original.fetch("sources").each do |source|
        target = by_id.fetch(copy_result.source_map.fetch(source.fetch("id"))) do
          fail "Lost original Source #{source.fetch('id')}"
        end
        %w[language selected render_js property class algorithm_sha256].each do |key|
          fail "Changed cloned Source #{source.fetch('id')} #{key}" unless source.fetch(key) == target.fetch(key)
        end
      end
      original.fetch("webpages").each do |page|
        copied_statements = by_pages.fetch(copy_result.webpage_map.fetch(page.fetch("id"))).fetch("statements")
          .index_by { |row| row.fetch("source_id") }
        page.fetch("statements").each do |statement|
          mapped_id = copy_result.source_map.fetch(statement.fetch("source_id"))
          copied = copied_statements.fetch(mapped_id) do
            fail "Lost Statement for #{page.fetch('url')} Source #{mapped_id}"
          end
          %w[property selected_individual manual status].each do |field|
            fail "Changed Statement #{page.fetch('url')} #{field}" unless copied.fetch(field) == statement.fetch(field)
          end
          expected_cache = cloned_cache(statement.fetch("cache"), copy_result.rdf_uri_map)
          event_list = page.fetch("class") == "ResourceList" &&
            page.fetch("statements").any? { |row| row["property"] == "RDF Class" && row["cache"] == "Event" }
          if event_list && statement.fetch("property") == "URI List" && expected_cache.present?
            begin
              parsed = JSON.parse(expected_cache)
              expected_cache = JSON.generate(QaCopyUriList.call(website: copy_result.website, values: parsed)) if
                parsed.is_a?(Array)
            rescue JSON::ParserError
              # The clone retains malformed historical payloads verbatim.
            end
          end
          fail "Changed cloned Statement cache for #{page.fetch('url')}" unless
            copied.fetch("cache") == expected_cache
        end
      end
      true
    end

    def self.cloned_cache(cache, uri_map)
      return cache if cache.nil?
      data = JSON.parse(cache)
      translate = lambda do |value|
        case value
        when String then uri_map.fetch(value, value)
        when Array then value.map { |part| translate.call(part) }
        when Hash then value.transform_values { |part| translate.call(part) }
        else value
        end
      end
      JSON.generate(translate.call(data))
    rescue JSON::ParserError
      uri_map.fetch(cache, cache)
    end

    # Once copied, all existing Event Statements (including manual/selected
    # flags and exact cached values) must survive every scenario, regardless of
    # active language or subsequent ResourceList discovery/import.
    def self.assert_existing_event_statements!(before:, after:)
      expected = before.fetch("webpages").select { |row| row.fetch("class") == "Event" }
      actual = after.fetch("webpages").index_by { |row| row.fetch("url") }
      expected.each do |page|
        current = actual.fetch(page.fetch("url")) { fail "Lost Event #{page.fetch('url')}" }
        fail "Event identity changed #{page.fetch('url')}" unless current.fetch("rdf_uri") == page.fetch("rdf_uri")
        fail "Event language changed #{page.fetch('url')}" unless current.fetch("language") == page.fetch("language")
        original_statements = page.fetch("statements")
        by_id = current.fetch("statements").index_by { |entry| entry.fetch("id") }
        original_statements.each do |record|
          now = by_id.fetch(record.fetch("id")) { fail "Lost Event Statement #{record.fetch('id')}" }
          fail "Event Statement modified #{record.fetch('id')}" unless now == record
        end
      end
      true
    end
  end
end
