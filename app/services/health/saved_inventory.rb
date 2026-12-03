module Health
  # Exact saved URL membership is measurable without claiming a fresh publisher
  # capture. Reuse discovery class/value and historical-evidence rules; never run
  # DSL or turn proposed URI keys into acquired/confirmed Event identities.
  class SavedInventory
    def self.call(evidence:)
      website = evidence.website
      lists = Distillator::TransitionEventInventory.list_pages(website.id).includes(:website).order(:id)
        .select { |page| website.active_resource_list_language?(page.language) }
      records = []
      urls = []
      class_names = RdfsClass.pluck(:name)
      lists.each do |page|
        statements = page.statements.joins(source: :property).where(selected_individual: true,
          sources: { selected: true, website_id: page.website_id }, properties: { label: ["RDF Class", "Webpage URL List"] }).includes(source: :property).to_a
        declaration = ResourceLists::DiscoveryClass.resolve(statements.select { |s| s.source.property.label == "RDF Class" },
          website_id: page.website_id, class_names: class_names)
        next if declaration.class_name.present? && declaration.class_name != "Event"
        row = { webpage_id: page.id, owner_website_id: page.website_id, language: page.language }
        payloads = statements.select { |s| s.source.property.label == "Webpage URL List" }
        reason = declaration.reason || (payloads.one? ? nil : "missing_or_ambiguous_saved_url_list")
        if reason
          records << row.merge(state: "unavailable", reason: reason)
          next
        end
        statement = payloads.first
        begin
          raise ArgumentError if statement.cache.to_s.bytesize > 10.megabytes
          values = JSON.parse(statement.cache.to_s)
          raise ArgumentError unless values.is_a?(Array)
          values = ResourceLists::DiscoveryValues.normalize(values, label: "Webpage URL List", website: website,
            allow_empty: true, allow_duplicates: true)
          urls.concat(values)
          records << row.merge(state: "measured_saved_content", statement_id: statement.id, saved_at: statement.cache_refreshed,
            latest_statement_status: statement.status, manual: statement.manual?, count: values.size)
        rescue JSON::ParserError, ArgumentError, URI::InvalidURIError
          records << row.merge(state: "unavailable", reason: "invalid_saved_url_list")
        end
      end
      measured = records.count { |row| row[:state] == "measured_saved_content" }
      complete = records.any? && measured == records.size
      all = urls.uniq
      expected = evidence.eligible_expected_urls(all)
      acquired_pages = website.webpages.event_pages.pluck(:url, :language, :rdf_uri, :resource_list_identity_pending)
      acquired = acquired_pages.map(&:first).uniq
      inactive = acquired_pages.reject { |_, language, _key, _pending| website.active_resource_list_language?(language) }.map(&:first).uniq
      known = measured.positive?
      { basis: "selected_saved_resource_list_statements", state: complete ? "available" : known ? "partial" : "unavailable",
        complete_saved_inventory: complete, independently_verified_current_inventory: false, lists: records,
        expected_count: (expected.size if known), acquired_expected_count: ((expected & acquired).size if known),
        missing_urls: (expected - acquired if known), additional_urls: (acquired - all - inactive if complete),
        retained_inactive_language_urls: inactive,
        excluded_by_current_historical_evidence: all - expected, raw_saved_url_count: (all.size if known),
        logical_event_resources: acquired_pages.reject { |_, _, key, pending| pending || key.blank? }
          .map { |_, _, key, _| ResourceLists::ReviewedImportManifest.identity(key) }.uniq.size }
    end
  end
end
