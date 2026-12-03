#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "json"
require "optparse"
require_relative "network_guard"
require_relative "generation"
output = nil
OptionParser.new { |p| p.on("--output DIRECTORY") { |v| output = v } }.parse!
raise "Disposable acceptance work DB required" unless ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV", "").match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_work\z/)
raise "Development only" unless ENV["RAILS_ENV"] == "development"
File.umask(0o077)
NetworkGuard = BilingualAcceptance::NetworkGuard
NetworkGuard.install!
require_relative "../../../config/environment"
require_relative "graph"
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
result = { "sites" => {}, "network_attempts" => NetworkGuard.attempts }
%w[placedesarts-com amphitheatrecogeco-com].each do |seedurl|
  site = Website.find_by!(seedurl: seedurl)
  protected_pages = site.webpages.order(:id).pluck(:id, :rdf_uri, :language, :archive_date)
  protected_statements = Statement.where(webpage_id: site.webpages).order(:id).pluck(:id, :source_id, :selected_individual, :manual, :status, :cache)
  original_language = site.default_language
  original_plan = site.resource_list_refresh_plan.deep_dup
  plan = Distillator::TransitionEventInventory.list_pages(site.id).to_h { |page| [page.id.to_s, { "mode" => "single" }] }
  modes = [["fr_only", "fr", "single"], ["en_only", "en", "single"], ["bilingual_fr_default", "fr", "bilingual"], ["bilingual_en_default", "en", "bilingual"], ["reverse", original_language, "all"]]
  stages = {}
  modes.each do |name, language, mode|
    stage = { "requested_default" => language, "requested_mode" => mode }
    ActiveRecord::Base.transaction(requires_new: true) do
      site.reload
      # Always exercise the default-language change independently of missing
      # EN ResourceList configuration. Never invent an uncaptured EN feed.
      site.update!(default_language: language)
      site.assign_attributes(resource_list_refresh_plan: name == "reverse" ? original_plan : plan,
        resource_list_language_mode: mode, auto_pair_events: mode == "bilingual")
      if site.valid?
        site.save!
        stage["configuration"] = "PASS"
      else
        stage["configuration"] = "INCONCLUSIVE"
        stage["configuration_issues"] = site.errors.attribute_names.map(&:to_s).uniq
        site.reload
      end
      identities = EventsController.new.publishable_events(seedurl).map(&:to_s).sort
      generation = BilingualAcceptance::Generation.call(identities)
      graph, errors = generation.values_at(:nodes, :failures)
      File.write(File.join(output, "#{seedurl}-#{name}.json"), JSON.generate(graph))
      stage["publishable_identities"] = identities
      stage["generation_errors"] = errors
      stage["stored_history_preserved"] = protected_pages == site.webpages.order(:id).pluck(:id, :rdf_uri, :language, :archive_date) &&
        protected_statements == Statement.where(webpage_id: site.webpages).order(:id).pluck(:id, :source_id, :selected_individual, :manual, :status, :cache) ? "PASS" : "FAIL"
      stage["discovery_import"] = { "status" => "INCONCLUSIVE", "reason" => "complete_captured_EN_FR_calendar_and_independent_event_evidence_required" }
      raise ActiveRecord::Rollback
    end
    stages[name] = stage
  end
  stages["reverse"]["original_configuration_restored"] = site.reload.default_language == original_language && site.resource_list_refresh_plan == original_plan ? "PASS" : "FAIL"
  result["sites"][seedurl] = stages
end
File.write(File.join(output, "lifecycle.json"), JSON.pretty_generate(result) + "\n")
puts JSON.generate(result["sites"].transform_values { |v| v.transform_values { |s| s["stored_history_preserved"] } })
