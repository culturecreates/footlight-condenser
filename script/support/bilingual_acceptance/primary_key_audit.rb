# frozen_string_literal: true

require "digest"
require "json"
require "uri"

module BilingualAcceptance
  # Independent, read-only primary-key audit. Image URLs come from the XML
  # records themselves; the operator candidate CSV is used only as an oracle.
  # No Dates, lastmod or natural order can manufacture a pairing key.
  class PrimaryKeyAudit
    LANGUAGES = %w[en fr].freeze

    def self.image_key(images)
      values = Array(images).map(&:to_s).map(&:strip).reject(&:empty?).uniq.sort
      values.empty? ? "" : "image-set:#{Digest::SHA256.hexdigest(JSON.generate(values))}"
    end

    def self.xml_entries(body)
      return [] unless body.to_s.lstrip.start_with?("<?xml", "<urlset")
      document = Nokogiri::XML(body) { |config| config.strict.nonet }
      return [] unless document.root&.name == "urlset"

      document.xpath("/*[local-name()='urlset']/*[local-name()='url']").filter_map do |node|
        url = node.at_xpath("./*[local-name()='loc']")&.text.to_s.strip
        language = if url.start_with?("https://www.placedesarts.com/en/event/")
          "en"
        elsif url.start_with?("https://www.placedesarts.com/evenement/")
          "fr"
        end
        next unless language

        images = node.xpath("./*[local-name()='image']/*[local-name()='loc']")
          .map { |image| image.text.strip }.reject(&:empty?).uniq.sort
        { "language" => language, "url" => url, "key" => image_key(images),
          "image_count" => images.size, "lastmod" => node.at_xpath("./*[local-name()='lastmod']")&.text.to_s.strip }
      end
    rescue Nokogiri::XML::SyntaxError
      []
    end

    def self.from_xml(documents:, oracle:)
      records = LANGUAGES.to_h { |language| [language, []] }
      examined = 0
      Array(documents).each do |document|
        entries = xml_entries(document["html"])
        next if entries.empty?

        examined += 1
        entries.each { |entry| records.fetch(entry.fetch("language")) << entry }
      end
      call(records: records, oracle: oracle).merge("xml_documents" => examined)
    end

    def self.call(records:, oracle: [])
      inventory = LANGUAGES.to_h do |language|
        by_url = {}
        Array(records.fetch(language)).each do |row|
          url = row.fetch("url").to_s
          key = row.fetch("key").to_s
          unless by_url.key?(url)
            by_url[url] = { "url" => url, "key" => key, "conflict" => false }
            next
          end
          previous = by_url.fetch(url)
          previous["conflict"] = true if previous["key"] != key
          previous["key"] = "" if previous["conflict"]
        end
        [language, by_url.values]
      end
      groups = LANGUAGES.to_h do |language|
        [language, inventory.fetch(language).reject { |row| row["key"].empty? || row["conflict"] }.group_by { |row| row["key"] }]
      end
      shared = groups.fetch("en").keys & groups.fetch("fr").keys
      matched, ambiguous = [], []
      shared.sort.each do |key|
        en = groups.fetch("en").fetch(key).map { |row| row.fetch("url") }
        fr = groups.fetch("fr").fetch(key).map { |row| row.fetch("url") }
        if en.one? && fr.one?
          matched << { "en" => en.first, "fr" => fr.first, "key" => key }
        else
          ambiguous << { "key" => key, "en_count" => en.size, "fr_count" => fr.size }
        end
      end
      # Do not use the external oracle to generate matches. Unrepresented
      # candidates remain unverified rather than being classified as wrong.
      expected = Array(oracle).to_h { |row| [row.fetch("english_url"), row.fetch("french_url")] }
      wrong = matched.select { |pair| expected.key?(pair.fetch("en")) && expected[pair.fetch("en")] != pair.fetch("fr") }
      checked = matched.count { |pair| expected[pair.fetch("en")] == pair.fetch("fr") }
      status = if inventory.values.any?(&:empty?) || matched.empty?
        "INCONCLUSIVE"
      elsif wrong.any?
        "FAIL"
      else
        "PASS"
      end
      { "status" => status, "basis" => "unique_full_image_set_only",
        "authorization" => "diagnostic_only_no_rdf_assignment",
        "inventory" => inventory.transform_values(&:size),
        "no_image_key" => inventory.transform_values { |entries| entries.count { |row| row["key"].empty? } },
        "conflicting_duplicate_url" => inventory.transform_values { |entries| entries.count { |row| row["conflict"] } },
        "unique_pairs" => matched.size, "ambiguous_image_groups" => ambiguous.size,
        "oracle_checked" => checked, "oracle_wrong" => wrong.size,
        "oracle_not_checked" => expected.size - checked - wrong.size,
        "pairs" => matched, "ambiguous" => ambiguous, "wrong" => wrong }
    end
  end
end
