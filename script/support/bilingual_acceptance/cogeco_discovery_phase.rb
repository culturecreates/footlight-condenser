#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "optparse"
require_relative "network_guard"
options = {}
OptionParser.new do |p|
  p.on("--calendars PATH") { |v| options[:calendars] = v }
  p.on("--output PATH") { |v| options[:output] = v }
end.parse!
raise "Disposable acceptance database required" unless ENV["RAILS_ENV"] == "development" && ENV.fetch("FOOTLIGHT_CONDENSER_DB_DEV", "").match?(/\Afootlight_condenser_acceptance_[a-z0-9_]+_work\z/)
BilingualAcceptance::NetworkGuard.install!
require_relative "../../../config/environment"
require_relative "cache"
require_relative "graph"
require_relative "extraction"
ActiveRecord::Base.logger = nil
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
ENV["REPLAY_FETCH"] = "1"
rows = JSON.parse(File.read(options.fetch(:calendars)))
cache = BilingualAcceptance::Cache.new(rows: rows)
extractor = BilingualAcceptance::Extraction.new(cache: cache)
site = Website.find_by!(seedurl: "amphitheatrecogeco-com")
before = site.webpages.order(:id).map(&:attributes)
config_before = site.attributes
sources_before = site.sources.order(:id).map(&:attributes)
statements_before = Statement.where(webpage_id: site.webpages).order(:id).map(&:attributes)
report = { "status" => "INCONCLUSIVE", "scope" => "eight_recorded_calendar_documents_not_pairing_authority", "network_attempts" => BilingualAcceptance::NetworkGuard.attempts }
Distillator::FetchReplay.with_loader(extractor.method(:loader)) do
  ActiveRecord::Base.transaction(requires_new: true) do
    begin
      original_site = site
      site = original_site.dup
      site.seedurl = "amphitheatrecogecoacceptance-com"
      site.name = "Cogeco offline acceptance fixture"
      site.test_copy_of_website_id = original_site.id
      site.resource_list_refresh_plan = {}
      site.auto_pair_events = false
      site.save!
      klass = RdfsClass.find_by!(name: "ResourceList")
      lists = %w[fr en].map do |lang|
        page = site.webpages.where(rdfs_class: klass, language: lang).first || site.webpages.new(rdfs_class: klass, language: lang, rdf_uri: "footlight:#{site.seedurl}_acceptance_calendar_#{lang}")
        page.update!(url: "https://www.amphitheatrecogeco.com#{lang == 'en' ? '/en/shows' : '/spectacles'}?p=1")
        ResourceLists::GroupTest::REQUIRED_LABELS.each do |label|
          property = Property.find_by!(label: label, rdfs_class: klass)
          site.sources.where(property: property).where("language=? OR language IS NULL OR language=''", lang).update_all(selected: false)
          dsl = case label
          when "RDF Class" then "manual=Event"
          when "Webpage URL List" then "url_xpath=//li[contains(concat(' ',normalize-space(@class),' '),' listingShows_wrapper ')]//h3[contains(@class,'listingShows_title')]/a/@href"
          else '%%RL-URL%%;uri="footlight"'
          end
          source = site.sources.create!(property: property, language: lang, selected: true, algorithm_value: dsl)
          page.statements.create!(source: source, selected_individual: true, status: "ok", cache: label == "RDF Class" ? "Event" : "[]")
        end
        page
      end
      raw = lists.to_h { |page| [page.id.to_s, { "mode" => "numbered", "page_parameter" => "p", "max_pages" => 4,
        "next_xpath" => "//ul[contains(@class,'mainPagination')]//a[@class='next']/@href",
        "terminal_xpath" => "//ul[contains(@class,'mainPagination')][not(.//a[@class='next'])]" }] }.merge("__language_mode" => "bilingual")
      site.update!(resource_list_refresh_plan: raw, default_language: "fr", auto_pair_events: true)
      plan = ResourceLists::DynamicDiscoveryPlan.parse(website: site, raw: raw)
      first = ResourceLists::DynamicDiscovery.call(website: site, plan: plan, fetch_mode: :replay)
      second = ResourceLists::DynamicDiscovery.call(website: site, plan: plan, fetch_mode: :replay)
      key = ->(snapshot) { snapshot.candidates.map { |c| [c.language, c.discovered_url, c.proposed_rdf_uri] } }
      report.merge!("collector_status" => first.status, "errors" => first.errors, "candidates" => first.candidates.size,
        "languages" => first.candidates.map(&:language).tally, "idempotent" => key.call(first) == key.call(second),
        "documents" => first.to_h.fetch("pages").size)
      File.write(File.join(options[:output], "cogeco-dynamic-snapshot.json"), JSON.pretty_generate(first.to_h))
      report["status"] = first.status == "complete_capture" && report["idempotent"] && first.candidates.size == 90 ? "PASS" : "FAIL"
    rescue StandardError => error
      report["error"] = { "class" => error.class.name, "message" => error.message.first(300) }
    ensure
      site = original_site if original_site
      raise ActiveRecord::Rollback
    end
  end
end
report["rollback"] = site.webpages.order(:id).map(&:attributes) == before && site.reload.attributes == config_before && site.sources.order(:id).map(&:attributes) == sources_before &&
  Statement.where(webpage_id: site.webpages).order(:id).map(&:attributes) == statements_before ? "PASS" : "FAIL"
report["status"] = "FAIL" unless report["rollback"] == "PASS"
File.write(File.join(options[:output], "cogeco-discovery-report.json"), JSON.pretty_generate(report))
puts JSON.generate(report)
