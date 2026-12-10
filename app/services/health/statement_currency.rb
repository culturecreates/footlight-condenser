# frozen_string_literal: true

module Health
  # The extraction-age and Source-update population, not a change to actual
  # refresh eligibility. Include individually selected values even when the
  # Source default is off; exclude protected manual values and other owners.
  module StatementCurrency
    VERSION = 2

    def self.rows(page_ids)
      Statement.joins(:source).where(webpage_id: page_ids, selected_individual: true)
        .pluck(:webpage_id, :manual, "sources.website_id", :cache_refreshed, "sources.updated_at", :source_id,
          "sources.selected", :status, :id)
    end

    def self.automatic?(own_source:, manual:)
      own_source && manual == false
    end

    def self.automatic_rows(rows, website_id:)
      rows.select { |_page_id, manual, owner| automatic?(own_source: owner == website_id, manual: manual) }
    end

    def self.predates_source_update?(row)
      stamp, updated = row.values_at(3, 4)
      stamp && updated && updated > stamp
    end

    def self.summarize(rows, website_id:, as_of:, target:)
      automatic = automatic_rows(rows, website_id: website_id)
      protected_rows = rows.select { |_page_id, manual, _owner, _stamp, _updated| manual == true }
      comparable = automatic.select { |_page_id, _manual, _owner, stamp, updated| stamp && updated }
      manual_comparable = protected_rows.select { |_page_id, _manual, _owner, stamp, updated| stamp && updated }
      { statement_population_version: VERSION,
        selected_statements: automatic.size, all_selected_statements: rows.size,
        manual_selected_statements: protected_rows.size,
        other_excluded_selected_statements: rows.size - automatic.size - protected_rows.size,
        oldest_selected_extraction_at: automatic.filter_map { |_page_id, _manual, _owner, stamp, _updated| stamp }.min,
        extraction_age_exceeded_or_missing: target && automatic.count { |_page_id, _manual, _owner, stamp, _updated| stamp.nil? || stamp < as_of - target },
        source_changed_since_extraction: comparable.count { |row| predates_source_update?(row) },
        source_update_comparable_statements: comparable.size,
        manual_predates_source_update: manual_comparable.count { |_page_id, _manual, _owner, stamp, updated| updated > stamp },
        manual_source_update_comparable_statements: manual_comparable.size }
    end
  end
end
