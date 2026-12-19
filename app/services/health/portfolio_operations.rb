# frozen_string_literal: true

module Health
  # Fast portfolio triage over saved scalar receipts, never a fleet-wide
  # Assessment. Latest receipt per producer, not a verified current graph.
  class PortfolioOperations
    LEVELS = {
      0 => "Infrastructure, acquisition and refresh", 1 => "Artsdata delivery", 2 => "ResourceList discovery",
      3 => "Event identity and lifecycle", 4 => "Publication-critical Statements",
      5 => "Other Statements", 6 => "Other operational findings"
    }.freeze

    def self.call(websites:, days: 30, as_of: Time.current, resource_lists: nil)
      new(websites, days, as_of, resource_lists).call
    end

    def initialize(websites, days, as_of, resource_lists = nil)
      raise ArgumentError, "Unsupported reporting window" unless ArtsdataAccounting::DAYS.include?(days)
      @sites = PortfolioScope.select(websites)
      @ids = @sites.map(&:id)
      @days, @as_of = days, as_of
      @resource_lists = resource_lists
      @routes = Rails.application.routes.url_helpers
    end

    def call
      collections = latest(ResourceListRefreshRun.all)
      publication_cycles = latest(Distillator::RefreshCycle.where(operation_kind: "publish"),
        Arel.sql("CASE WHEN error_message LIKE 'Export requires review%' THEN true ELSE false END"))
      refresh = RefreshObservation.for_websites(@sites, as_of: @as_of)
      resource_lists = @resource_lists || ResourceListObservation.for_websites(@sites, as_of: @as_of, refreshes: refresh)
        .transform_values { |row| ResourceListObservation.compact(row) }
      deliveries = DeliveryExpectation.for_websites(@sites, as_of: @as_of)
      lifecycle = latest(EventLifecycleRun.where(mode: "apply"))
      callbacks = latest_delivery_callbacks
      blocked = MonitoringIssue.open_issues.where(seedurl: @sites.map(&:seedurl), kind: "blocked_fetch").group(:seedurl).count(:id)
      adjustments = PriorityAdjustments.for_websites(@sites, as_of: @as_of)
      findings = @sites.flat_map do |site|
        rows = []
        client = Distillator::Cohorts::Matcher.match?(site, "client_sites")
        add = ->(priority, code, state, summary, at, path) do
          rows << { priority: priority, code: code, state: state, summary: summary, observed_at: at,
            website_id: site.id, website_name: site.name, client: client, business_importance: site.business_importance,
            intervention_tier: OperationalOrder.tier(priority, client: client), path: path }
        end
        if (delivery = deliveries.fetch(site.id))[:state] == "overdue"
          add.call(1, DeliveryExpectation::CODE, "danger", delivery[:summary], delivery[:deadline], @routes.messages_path(seedurl: site.seedurl))
          rows.last.merge!(deadline: delivery[:deadline], scheduled_at: delivery[:scheduled_at], last_successful_import_at: delivery[:last_successful_import_at])
        end
        callbacks.fetch(site.seedurl, []).each do |id, at, evidence|
          stage, outcome = evidence.values_at(:stage, :outcome)
          next unless (stage == "import_callback" && outcome == "not_confirmed") ||
            (stage == "post_import_callback" && outcome == "failed")
          add.call(1, stage, "danger", stage == "import_callback" ?
            "Latest import acceptance not confirmed (recorded callback)." : "Latest post-import callback reports failure.",
            at, @routes.message_path(id))
        end
        if (publication = publication_cycles[site.id]) && publication[2] == "failed" && publication[4]
          add.call(1, "scheduled_export_failed", "danger", "Latest scheduled export failed.", publication[3],
            @routes.website_refresh_diagnostics_path(site, cycle_id: publication[1]))
        end
        observation = refresh.fetch(site.id)
        if (count = observation[:task_counts].fetch("completed_with_issues", 0)).positive?
          add.call(4, "event_extraction_completed_with_issues", "caution",
            "#{count} Webpage refresh tasks completed with extraction issues; unrelated processing and eligible publication may proceed. Review the affected pages; failed discovery is not verified inventory.",
            observation[:cycle_updated_at], @routes.website_refresh_diagnostics_path(site, cycle_id: observation[:cycle_id]))
          rows.last.merge!(affected_count: count, affected_unit: "webpage refresh tasks", cycle_id: observation[:cycle_id])
        end
        if (issue = resource_lists.fetch(site.id)[:issue])
          add.call(issue[:priority], issue[:code], issue[:state], issue[:summary], issue[:observed_at],
            @routes.website_refresh_diagnostics_path(site, cycle_id: observation[:cycle_id]))
          rows.last.merge!(issue.slice(:affected_count, :affected_unit), cycle_id: observation[:cycle_id])
        end
        if observation[:issue]
          issue = observation.fetch(:issue)
          add.call(issue[:priority], issue[:code], issue[:state], issue[:summary], issue[:observed_at],
            @routes.website_refresh_diagnostics_path(site, cycle_id: observation[:cycle_id]))
          rows.last.merge!(issue.slice(:attention_rank, :affected_count, :affected_unit, :affected_webpages), cycle_id: observation[:cycle_id])
        end
        if (receipt = collections[site.id]) && receipt[2] == "failed"
          add.call(2, "collection_failed", "danger", "Latest ResourceList collection/reconciliation failed.", receipt[3],
            @routes.website_path(site, anchor: "resource-list-refresh"))
        end
        if (receipt = lifecycle[site.id]) && receipt[2].in?(%w[failed stale enqueue_failed batch_limit no_progress])
          add.call(3, "lifecycle_attention", "caution", "Latest applied lifecycle operation requires review (#{receipt[2].humanize}).", receipt[3],
            @routes.website_path(site, anchor: "saved-event-lifecycle"))
        end
        schedule = ScheduleObservation.call(website: site, as_of: @as_of)
        if schedule[:state] == "configuration_incomplete"
          add.call(6, "schedule_incomplete", "caution", "Refresh schedule prerequisites are incomplete.", site.updated_at, @routes.website_path(site))
        end
        if blocked.fetch(site.seedurl, 0).positive?
          add.call(6, "blocked_fetches", "caution", "#{blocked[site.seedurl]} open monitored fetch-block incidents; serving impact unverified.", nil,
            @routes.monitoring_path(seedurl: site.seedurl))
        end
        PriorityAdjustments.apply(site, "portfolio", rows, adjustments).map do |row|
          row.merge(intervention_tier: OperationalOrder.tier(row.fetch(:effective_priority, row[:priority]), client: client))
        end
      end
      findings.sort_by! { |row| OperationalOrder.key(row, client: row[:client], importance: row[:business_importance], name: row[:website_name], website_id: row[:website_id]) }
      { basis: "latest_retained_scalar_receipts", as_of: @as_of, days: @days, delivery_from: @as_of - @days.days,
        websites: @sites.size, findings: findings, resource_lists: resource_lists, system_health: "unverified",
        publication_requirements: "not_assessed", statement_health: "not_assessed" }
    end

    private

    def latest(scope, *extra)
      scope.where(website_id: @ids).order(Arel.sql("website_id, id DESC"))
        .pluck(Arel.sql("DISTINCT ON (website_id) website_id"), :id, :status, :updated_at, *extra)
        .index_by(&:first)
    end

    def latest_delivery_callbacks
      # Only retrieve one latest callback of each relevant stage per artifact
      # within the selected reporting window. The classifier interprets it.
      # SQL prefixes restrict candidates; no payload is included in results.
      stage = "CASE WHEN message ILIKE 'Artsdata import result:%' THEN 1 ELSE 2 END"
      publications = Distillator::Publication.latest_for_websites(@sites, as_of: @as_of)
      legacy_artifacts = @sites.reject { |site| publications.key?(site.id) }.map(&:seedurl)
      current_messages = Message.where(publication_id: publications.values.map(&:id))
        .or(Message.where(publication_id: nil, artifact: legacy_artifacts))
      current_messages.where(created_at: (@as_of - @days.days)..@as_of)
        .where("message ILIKE ? OR message ILIKE ?", "Artsdata import result:%", "Artsdata post import SPARQLs result:%")
        .order(Arel.sql("artifact, #{stage}, created_at DESC, id DESC"))
        .pluck(Arel.sql("DISTINCT ON (artifact, #{stage}) artifact"), :id, :created_at, :message)
        .each_with_object({}) do |(artifact, id, at, body), out|
          (out[artifact] ||= []) << [id, at, ArtsdataMessage.classify(body)]
        end
    end
  end
end
