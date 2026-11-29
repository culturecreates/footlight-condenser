# frozen_string_literal: true

require "json"
require "uri"

module ResourceLists
  # Compare saved, selected ResourceList outputs before or after AddWebpages.
  # Does not refresh Sources, create Webpages, or change any RDF identity.
  # The caller selects the *destination* Website, not an arbitrary public URL.
  class StoredPairingAudit
    MAX_PAGES = 250
    Result = Struct.new(:status, :natural, :keyed, :observed, :observed_date, :sources, :warnings,
      :destination_website_id, keyword_init: true)

    def self.call(website:)
      new(website: website).call
    end

    def initialize(website:)
      @website = website
    end

    def call
      raise ArgumentError, "Website must be persisted" unless @website&.persisted?

      lists = Distillator::TransitionEventInventory.list_pages([@website.id])
        .where(language: %w[en fr]).includes(:website).order(:id).to_a
      warnings = []
      return Result.new(status: "no_lists", sources: [], warnings: ["No EN/FR ResourceLists for destination"],
        destination_website_id: @website.id) if lists.empty?
      raise ArgumentError, "Too many ResourceList inputs" if lists.size > MAX_PAGES

      statements = Statement.joins(source: :property)
        .where(webpage_id: lists.map(&:id), selected_individual: true, sources: { selected: true })
        .where(properties: { label: %w[Webpage\ URL\ List URI\ List RDF\ Class] })
        .includes(source: :property).to_a.group_by(&:webpage_id)

      inputs = lists.filter_map do |list|
        entry = extract_list(list, statements.fetch(list.id, []), warnings)
        entry unless entry[:skip]
      end
      if inputs.empty?
        return Result.new(status: "no_event_lists", sources: [],
          warnings: warnings + ["No event ResourceLists among the selected inputs"],
          destination_website_id: @website.id)
      end
      # Order conventional numbered pages numerically; fallback is stable URL
      # ordering for other site-specific schemes. None proves complete discovery.
      ordered = inputs.sort_by { |entry| [entry[:language], *page_order(entry[:page_url])] }
      warnings << "Configured ResourceList page order is heuristic, not verified live traversal" if lists.size > 2
      pages = {}
      expected = []
      ordered.each do |entry|
        tuple = [entry[:language], entry[:id].to_s]
        expected << tuple
        pages[tuple] = { status: entry[:valid] ? "observed" : "unverified",
          problems: entry[:errors], cards: entry[:cards] }
      end
      languages = expected.map(&:first).uniq.sort
      if languages != %w[en fr]
        return Result.new(status: "missing_language", sources: ordered, warnings: warnings + ["Both EN and FR selected ResourceLists are required"],
          destination_website_id: @website.id)
      end

      urls = ordered.flat_map { |entry| entry[:cards].map { |card| card[:url] } }.uniq
      metadata = selected_event_metadata(urls, warnings)
      natural = PairingComparison.call(pages: pages, expected_pages: expected,
        mode: :natural, metadata_by_url: metadata)
      keyed = if ordered.all? { |entry| entry[:keyed] && entry[:valid] }
        PairingComparison.call(pages: pages, expected_pages: expected,
          mode: :keyed, metadata_by_url: metadata)
      else
        warnings << "Key alignment needs selected URI Lists with matching URL counts; natural comparison remains available"
        nil
      end
      observed = observed_comparison(ordered, metadata, warnings)
      observed_date = date_comparison(ordered, metadata, warnings) if observed
      if keyed
        preserved_identity_mismatches = 0
        keyed.rows.each do |row|
          next unless row[:status] == "candidate_pair"
          en_uri = row[:en].one? ? row[:en].first.dig(:metadata, :rdf_uri).presence : nil
          fr_uri = row[:fr].one? ? row[:fr].first.dig(:metadata, :rdf_uri).presence : nil
          uris = [en_uri, fr_uri].compact.uniq
          if uris.size > 1
            row[:status] = "existing_rdf_uri_conflict"
            warnings << "Stored EN/FR RDF identities conflict for key #{row[:key]}"
          elsif uris.any? && uris.first != row[:key]
            if en_uri.present? && fr_uri.present? && en_uri == fr_uri
              # Pairing is corroborated by the *same existing RDF identity*.
              # A different proposed URI is a migration/minting question,
              # not evidence that EN and FR are mismatched. Import remains
              # blocked by ReviewedImportManifest until separately reviewed.
              row[:identity_note] = "Selected URI List key differs from the shared, preserved RDF identity; do not remint"
              preserved_identity_mismatches += 1
            else
              row[:status] = "stored_identity_disagrees_with_uri_list"
              warnings << "Stored RDF identity differs from cached URI List key #{row[:key]}"
            end
          end
        end
        if preserved_identity_mismatches.positive?
          warnings << "#{preserved_identity_mismatches} existing EN/FR pairs share RDF identity but propose different URI List keys; preserve identities and review import compatibility separately"
        end
      end

      Result.new(status: natural.status == "comparison_ready" ? "ready_for_visual_check" : natural.status,
        natural: natural, keyed: keyed, observed: observed, observed_date: observed_date,
        sources: ordered, warnings: warnings.uniq,
        destination_website_id: @website.id)
    end

    private

    def observed_comparison(ordered, metadata, warnings)
      unless ordered.all? { |entry| entry[:valid] && entry[:observed_urls].is_a?(Array) }
        warnings << "Original website order was not recorded for both selected URL Lists; the next normal extraction can capture it"
        return nil
      end

      # A single page per language is order-authoritative *within that page*.
      # Multi-page configured order is heuristic until live traversal is verified.
      counts = ordered.group_by { |entry| entry[:language] }.transform_values(&:size)
      if counts.values.any? { |count| count != 1 }
        warnings << "Original website order unavailable: multiple ResourceList pages lack verified traversal order"
        return nil
      end

      timestamps = ordered.map { |entry| entry[:refreshed_at] }
      if timestamps.any?(&:nil?) || timestamps.max - timestamps.min > 10.minutes
        warnings << "Original website order unavailable: EN/FR observations are not from aligned refresh epochs"
        return nil
      end

      pages = {}
      expected = []
      ordered.each do |entry|
        tuple = [entry[:language], entry[:id].to_s]
        expected << tuple
        pages[tuple] = { status: "observed", problems: [],
          cards: entry[:observed_urls].each_with_index.map { |url, index| { url: url, original_position: index + 1 } } }
      end
      PairingComparison.call(pages: pages, expected_pages: expected,
        mode: :observed, metadata_by_url: metadata)
    end

    def date_comparison(ordered, metadata, warnings)
      coverage = ordered.sum { |entry| entry.fetch(:observed_urls).count { |url| metadata.dig(url, :date_sort).present? } }
      if coverage.zero?
        warnings << "Date ordering unavailable: no selected Event Date Statements for observed URLs"
        return nil
      end

      pages = {}
      expected = []
      ordered.each do |entry|
        tuple = [entry[:language], entry[:id].to_s]
        expected << tuple
        cards = entry.fetch(:observed_urls).each_with_index.map do |url, index|
          { url: url, original_position: index + 1 }
        end
        cards.sort_by! do |card|
          date = metadata.dig(card[:url], :date_sort)
          [date.present? ? 0 : 1, date.to_s, card[:original_position]]
        end
        pages[tuple] = { status: "observed", problems: [], cards: cards }
      end
      PairingComparison.call(pages: pages, expected_pages: expected,
        mode: :observed, metadata_by_url: metadata)
    end

    def page_order(value)
      uri = URI.parse(value)
      query = URI.decode_www_form(uri.query.to_s)
      page_params = query.select { |key, _| key == "page" }
      path = uri.path.sub(%r{/+\z}, "")
      path_match = %r{(/page/)(\d+)\z}i.match(path)
      # Ambiguous page addresses keep stable URL order, never guessed traversal.
      if page_params.size > 1 || (path_match && page_params.any?)
        return [uri.host.to_s, path, query.sort, 1, value]
      end
      page_param = page_params.first&.last
      number = page_param || path_match&.[](2)
      page_number = number&.match?(/\A(?:0|[1-9]\d*)\z/) ? number.to_i : 1
      base_path = path_match ? path[0...path_match.begin(0)] : path
      [uri.host.to_s, base_path, query.reject { |key, _| key == "page" }.sort, page_number, value]
    rescue URI::InvalidURIError, ArgumentError
      ["", value, [], 0, value]
    end

    def extract_list(page, statements, warnings)
      entry = { id: page.id, language: page.language, page_url: page.url, owner: page.website.seedurl,
        valid: false, keyed: false, cards: [], errors: [] }
      if page.website_id != @website.id && page.discovery_target_website_id != @website.id
        entry[:errors] << "wrong_destination_website"
        return entry
      end
      by_label = statements.group_by { |statement| statement.source.property.label }
      classes = Array(by_label["RDF Class"]).select { |row| row.source.website_id == page.website_id }
        .map { |row| row.cache.to_s.strip }.uniq
      if classes.one? && classes.first.present? && classes.first != "Event"
        entry[:skip] = true
        return entry
      end
      warnings << "List #{page.id}: RDF Class not confirmed as Event" unless classes == ["Event"]
      selected_url = selected_one(by_label["Webpage URL List"], page, entry)
      # URI List is optional for a URL-only audit. Malformed or stale URI
      # evidence disables key grouping, but must never hide valid URL rows.
      key_issues = { errors: [] }
      selected_uri = selected_one(by_label["URI List"], page, key_issues, optional: true)
      return entry unless selected_url

      urls = read_list(selected_url, entry, "Webpage URL List")
      return entry unless urls

      uris = selected_uri && read_list(selected_uri, key_issues, "URI List")
      key_issues[:errors] << "URI List and URL List lengths differ" if uris && uris.size != urls.size
      if uris
        if selected_url.cache_refreshed.nil? || selected_uri.cache_refreshed.nil?
          key_issues[:errors] << "URI List and URL List need refresh timestamps for key alignment"
        elsif (selected_url.cache_refreshed - selected_uri.cache_refreshed).abs > 10.minutes
          key_issues[:errors] << "URI List refresh is not aligned with URL List"
        end
      end
      uris = nil if key_issues[:errors].any?
      warnings.concat(key_issues[:errors].map { |error| "List #{page.id}: #{error}" })
      entry[:keyed] = !!uris
      entry[:cards] = urls.each_with_index.map do |url, index|
        { url: url, key: uris ? uris[index] : "" }
      end
      entry[:valid] = entry[:errors].empty?
      entry[:refreshed_at] = selected_url.cache_refreshed
      entry[:uri_refreshed_at] = selected_uri&.cache_refreshed
      # The same DSL can visit several calendars before transforming the
      # final array. Select the original output for this specific page.
      entry[:observed_urls] = ObservedUrlOrder.urls_for(selected_url, page_url: page.url)
      warnings << "Selected Webpage URL List has no refresh timestamp (#{page.id})" unless selected_url.cache_refreshed
      entry
    end

    def selected_one(rows, page, entry, optional: false)
      all = Array(rows).select { |row| row.source.website_id == page.website_id }
      if all.empty?
        entry[:errors] << "Missing selected #{optional ? 'URI List (keyed mode unavailable)' : 'Webpage URL List'}" unless optional
        return nil
      end
      if all.size != 1
        entry[:errors] << "Ambiguous selected #{optional ? 'URI List' : 'Webpage URL List'}"
        return nil
      end
      row = all.first
      unless Webpage::PUBLISHABLE_STATUSES.include?(row.status)
        entry[:errors] << "Invalid status for #{row.source.property.label}"
        return nil
      end
      row
    end

    def read_list(statement, entry, label)
      data = JSON.parse(statement.cache.to_s)
      unless data.is_a?(Array) && data.all? { |item| item.is_a?(String) && item.present? }
        entry[:errors] << "Invalid #{label} payload"
        return nil
      end
      data
    rescue JSON::ParserError
      entry[:errors] << "Malformed #{label} JSON"
      nil
    end

    def selected_event_metadata(urls, warnings)
      rows = @website.webpages.event_pages.where(url: urls).pluck(:id, :url, :language, :rdf_uri)
      titles = Statement.joins(source: :property)
        .where(webpage_id: rows.map(&:first), selected_individual: true,
          sources: { selected: true, website_id: @website.id },
          properties: { label: "Title" }, status: %w[ok updated])
        .pluck(:webpage_id, :cache).group_by(&:first)
      dates = SavedEventDates.for_webpages(website: @website,
        webpages: rows.map { |id, url, _language, _rdf_uri| [id, url] })
      metadata = rows.to_h do |id, url, _language, rdf_uri|
        candidates = Array(titles[id]).map(&:last).reject(&:blank?).uniq
        date = dates.fetch(url, {})
        [url, { rdf_uri: rdf_uri, event_webpage_id: id, title: candidates.one? ? candidates.first : nil }
          .merge(date).merge(date.empty? ? {} : { date_provenance: "direct" })]
      end

      # Share the *display/sort evidence*, not the Statement, only for an
      # unambiguous pair of persisted EN/FR Webpages with the same RDF identity.
      # Inspect all website owners of the identity (not just the selected URLs)
      # so a third Webpage cannot silently make a projection look authoritative.
      identities = rows.filter_map { |_id, _url, _language, rdf_uri| rdf_uri.presence }.uniq
      owners = @website.webpages.event_pages.where(rdf_uri: identities)
        .pluck(:url, :language, :rdf_uri).group_by(&:last)
      owners.each do |rdf_uri, members|
        next unless members.size == 2 && members.map { |_url, language, _rdf| language }.sort == %w[en fr]
        en_url, fr_url = %w[en fr].map { |language| members.find { |item| item[1] == language }.first }
        next unless metadata.key?(en_url) && metadata.key?(fr_url)

        en_date, fr_date = dates[en_url], dates[fr_url]
        if en_date && fr_date
          next if en_date[:date_values] == fr_date[:date_values]

          metadata[en_url][:date_conflict] = true
          metadata[fr_url][:date_conflict] = true
          warnings << "Different saved EN/FR Dates for shared RDF identity #{rdf_uri}; verify both Statements"
        elsif en_date || fr_date
          source_language, target_url, source_date = en_date ? ["EN", fr_url, en_date] : ["FR", en_url, fr_date]
          metadata[target_url].merge!(source_date)
          metadata[target_url][:date_provenance] = "shared_from_#{source_language.downcase}"
        end
      end
      metadata
    end
  end
end
