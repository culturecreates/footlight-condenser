# frozen_string_literal: true

# Read-only inventory for the already selected/verified Danse Danse QA copy.
# Launched only through script/run_danse_danse_qa.sh --inspect.
require "json"

website = Website.find_by!(seedurl: "dansedansetest-ca")
abort "Only the unscheduled shadow Danse Danse QA copy is eligible" unless
  ResourceLists::DanseDanseKeyedPreview.eligible?(website)

list_class = RdfsClass.find_by(name: "ResourceList")
lists = list_class ? website.webpages.where(rdfs_class_id: list_class.id).order(:language, :id).to_a : []
labels = ResourceLists::GroupTest::REQUIRED_LABELS
list_ids = lists.map(&:id)
selected = Statement.where(webpage_id: list_ids, selected_individual: true)
  .joins(source: :property)
  .where(sources: { selected: true }, properties: { label: labels })
  .includes(source: :property).to_a.group_by(&:webpage_id)
date_sources = ResourceLists::StrictPairingVerification.date_sources(website)
plan = website.resource_list_refresh_plan
result = {
  qa_site: {
    id: website.id, seedurl: website.seedurl,
    original_seedurl: website.test_copy_of_website&.seedurl,
    default_language: website.default_language,
    distillator_mode: website.distillator_mode,
    refresh_scheduled: website.refresh_scheduled?,
    resource_list_language_mode: website.resource_list_language_mode,
    auto_pair_events: website.auto_pair_events?,
    exclude_past_events: website.exclude_past_events?,
    pairing_verification_mode: website.pairing_verification_mode,
    resource_list_refresh_plan: plan
  },
  resource_lists: lists.map do |list|
    group = selected.fetch(list.id, [])
    {
      id: list.id, language: list.language, url: list.url, rdf_uri: list.rdf_uri,
      sources: labels.to_h do |label|
        matches = group.select { |row| row.source.property.label == label }
        [label, matches.map do |row|
          source = row.source
          { statement_id: row.id, source_id: source.id,
            source_language: source.language, statement_manual: row.manual?,
            source_algorithm: source.algorithm_value.to_s.first(500),
            source_render_js: source.render_js? }
        end]
      end
    }
  end,
  event_date_sources: date_sources.map do |source|
    { id: source.id, language: source.language,
      property: source.property.label, algorithm: source.algorithm_value.to_s.first(500) }
  end,
  stored_event_webpages: website.webpages.event_pages.group(:language).count,
  checks: {
    has_two_languages: lists.map(&:language).uniq.sort == %w[en fr],
    list_count: lists.size,
    configured_list_ids_match: plan.is_a?(Hash) &&
      plan.keys.grep(/\A\d+\z/).sort == list_ids.map(&:to_s).sort,
    selected_source_counts: lists.to_h do |list|
      [list.id, labels.to_h do |label|
        [label, selected.fetch(list.id, []).count { |row| row.source.property.label == label }]
      end]
    end
  }
}
puts JSON.pretty_generate(result)
