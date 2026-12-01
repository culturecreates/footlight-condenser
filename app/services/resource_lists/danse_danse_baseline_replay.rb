# frozen_string_literal: true

module ResourceLists
  # Rebuilds an original Danse Danse Website from a private JSON baseline.
  # ONLY for transactional, branch-isolated Rails tests. No network calls.
  # Not a production restoration or a staging database import mechanism.
  class DanseDanseBaselineReplay
    Invalid = Class.new(ArgumentError)
    Result = Data.define(:website, :source_map, :webpage_map)

    def self.call(snapshot:)
      raise Invalid, "Baseline replay is restricted to the isolated test environment" unless Rails.env.test?
      raise Invalid, "Expected Danse Danse original snapshot version 1" unless
        snapshot.is_a?(Hash) && snapshot["version"] == DanseDanseParitySnapshot::VERSION &&
        snapshot["seedurl"] == "dansedanse-ca"
      raise Invalid, "The original Danse Danse website already exists" if Website.exists?(seedurl: "dansedanse-ca")
      sources = snapshot.fetch("sources")
      pages = snapshot.fetch("webpages")
      raise Invalid, "Invalid replay inventory" unless sources.is_a?(Array) && pages.is_a?(Array) &&
        sources.size <= 1_000 && pages.size <= 20_000 &&
        sources.map { |row| row.fetch("id") }.uniq.size == sources.size &&
        pages.map { |row| row.fetch("id") }.uniq.size == pages.size
      raise Invalid, "Cannot replay external references without an explicit mapping" if
        pages.any? { |page| page.fetch("has_external_refs", false) }

      data = snapshot.fetch("website")
      Website.transaction do
        original = Website.create!(name: data.fetch("name"), seedurl: "dansedanse-ca",
          graph_name: data.fetch("graph_name"), default_language: data.fetch("default_language"),
          pairing_verification_mode: data.fetch("pairing_verification_mode", "fast"),
          distillator_mode: "legacy", monitorable: false,
          schedule_every_days: nil, schedule_time: nil, last_refresh: nil)
        klass_map = {}
        find_class = ->(name) { klass_map[name] ||= RdfsClass.find_or_create_by!(name: name) }
        props = {}
        source_map = sources.to_h do |row|
          property = props[row.fetch("property_ref")] ||= Property.create!(
            row.fetch("property_attributes").merge(rdfs_class: find_class.call(row.fetch("class"))))
          source = original.sources.create!(row.fetch("attributes").merge(property: property))
          [row.fetch("id"), source.id]
        end
        output_map = {}
        webpage_map = pages.to_h do |row|
          output = row["jsonld_output"]
          jsonld = if output
            key = JSON.generate(output)
            output_map[key] ||= JsonldOutput.create!(output)
          end
          page = original.webpages.create!(
            row.fetch("attributes").merge(rdfs_class: find_class.call(row.fetch("class")),
              jsonld_output: jsonld))
          # Preserve historical archive dates, including nil, across test replay.
          page.update_column(:archive_date, row.fetch("attributes").fetch("archive_date"))
          [row.fetch("id"), page.id]
        end
        now = Time.current
        pages.each_slice(200) do |slice|
          rows = slice.flat_map do |page|
            page.fetch("statements").map do |entry|
              entry.fetch("attributes").merge(
                source_id: source_map.fetch(entry.fetch("source_id")),
                webpage_id: webpage_map.fetch(page.fetch("id")),
                created_at: now, updated_at: now)
            end
          end
          Statement.insert_all!(rows) if rows.any?
        end
        original_plan = data.fetch("resource_list_refresh_plan", {})
        if original_plan.is_a?(Hash) && original_plan.any?
          mapped_plan = original_plan.to_h do |id, config|
            [%w[__language_mode __pairing_mode].include?(id) ? id : webpage_map.fetch(Integer(id, 10)).to_s, config]
          end
          original.update!(resource_list_refresh_plan: mapped_plan,
            auto_pair_events: data.fetch("auto_pair_events", false),
            exclude_past_events: data.fetch("exclude_past_events", false))
        end
        Result.new(website: original, source_map: source_map, webpage_map: webpage_map)
      end
    end
  end
end
