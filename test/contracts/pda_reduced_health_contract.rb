# Opt-in private-data acceptance. Missing evidence is an error, never a skip or
# an empty Dates result. Invoke only through script/run_local_tests.sh.
require "test_helper"
require "digest"

class PdaReducedHealthContract < ActiveSupport::TestCase
  self.fixture_table_names = []
  OFFSET = 1_500_000_000

  setup do
    path = ENV.fetch("PDA_HEALTH_FIXTURE")
    @fixture = JSON.parse(File.read(path))
    raise "Wrong immutable snapshot" unless @fixture.dig("provenance", "dump_sha256") == "7d604e113e2124785d2304c9fa73445e6c5f0a97f6adf5abaacfca765dd63ba1"
    raise "Unexpected dataset" unless @fixture.dig("reduction", "event_pages") == 432
    travel_to Time.zone.local(2026, 12, 3, 12)
    @class_ids = @fixture.fetch("tables").fetch("rdfs_classes").to_h do |row|
      [row.fetch("id"), RdfsClass.find_or_create_by!(name: row.fetch("name")).id]
    end
    { "properties" => Property, "websites" => Website, "sources" => Source,
      "webpages" => Webpage, "statements" => Statement }.each do |table, model|
      records = @fixture.fetch("tables").fetch(table).map do |raw|
        raw.each_with_object({}) do |(key, value), row|
          next unless model.column_names.include?(key)
          row[key] = if value.nil?
            nil
          elsif key == "rdfs_class_id"
            @class_ids.fetch(value)
          elsif key == "id" || %w[website_id property_id source_id webpage_id discovery_target_website_id].include?(key)
            value.to_i + OFFSET
          elsif model.type_for_attribute(key).type == :jsonb && value.is_a?(String)
            JSON.parse(value)
          else
            value
          end
        end
      end
      raise "Fixture IDs already in use" if model.where(id: records.map { |r| r.fetch("id") }).exists?
      model.insert_all!(records) if records.any?
    end
    @site = Website.find(@fixture.fetch("website_id").to_i + OFFSET)
  end

  def report = Health::Assessment.call(website: @site)

  test "reduced inventory is explicit and preserves all current identities" do
    assert_equal 432, @site.webpages.event_pages.count
    assert_equal 513, @site.webpages.count
    assert_equal 543, @fixture.dig("reduction", "omitted_audited_identities").size
    assert_equal 8, @fixture.dig("reduction", "retained_audited_historical_sample").size
    assert_equal 0, @fixture.dig("reduction", "omitted_current")
    assert_equal 57, @fixture.dig("baseline", "missing_urls").size
    inventory = report.fetch(:saved_inventory)
    assert_equal 428, inventory[:expected_count]
    assert_equal [], inventory[:missing_urls]
    assert_equal 4, inventory[:additional_urls].size
    assert_equal false, inventory[:independently_verified_current_inventory]
  end

  test "selected and unselected reviewed Statements preserve their exact saved values" do
    reviewed = @fixture.fetch("tables").fetch("statements").select { |row| row["manual"] == "t" }
    assert_equal 3264, reviewed.size
    assert_equal 1296, reviewed.count { |row| row["selected_individual"] != "t" }
    actual = Statement.where(id: reviewed.map { |row| row.fetch("id").to_i + OFFSET }).index_by(&:id)
    assert reviewed.all? { |row|
      statement = actual.fetch(row.fetch("id").to_i + OFFSET)
      statement.cache == row["cache"] && statement.status == row["status"] && statement.manual? &&
        statement.selected_individual? == (row["selected_individual"] == "t")
    }
    assert_equal 4997, Statement.where(webpage_id: @site.webpages.select(:id)).count
    assert_equal 0, Statement.where(webpage_id: @site.webpages.select(:id)).where.not(source_id: @site.sources.select(:id)).count
  end

  test "all source DSL is preserved without executing it" do
    expected = @fixture.fetch("tables").fetch("sources")
    assert_equal 82, @site.sources.count
    actual = @site.sources.index_by(&:id)
    assert expected.all? { |raw| Digest::SHA256.hexdigest(actual.fetch(raw.fetch("id").to_i + OFFSET).algorithm_value) == raw.fetch("original_algorithm_sha256") }
  end

  test "Health separates current unresolved and historical resources without inventing receipts" do
    result = report
    assert_equal 194, result.dig(:cohorts, :current_resolved_events)
    assert_equal 238, result.dig(:cohorts, :temporally_unresolved_resources)
    assert_equal 0, result.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 154, result.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_equal 0, @site.resource_list_exclusions.count
    assert_equal false, result.dig(:confidence, :independent_inventory)
    assert_equal false, result.dig(:configuration_readiness, :verified)
  end

  test "repeated saved assessment cannot fetch refresh pair or modify reviewed data" do
    Distillator::FetchService.expects(:fetch_result).never
    CoordinatedResourceListRefreshJob.expects(:perform_later).never
    before = @site.webpages.order(:id).pluck(:id, :rdf_uri, :updated_at)
    statements = Statement.where(webpage_id: @site.webpages.select(:id)).order(:id)
    before_statements = statements.pluck(:id, :cache, :status, :manual, :selected_individual, :updated_at)
    assert_no_difference ["Statement.count", "Webpage.count", "ResourceListRefreshRun.count", "ResourceListExclusion.count"] do
      2.times { report }
    end
    assert_equal before, @site.webpages.order(:id).pluck(:id, :rdf_uri, :updated_at)
    assert_equal before_statements, statements.pluck(:id, :cache, :status, :manual, :selected_individual, :updated_at)
  end
end
