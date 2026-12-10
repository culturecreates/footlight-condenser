# frozen_string_literal: true

module Health
  # Fast portfolio triage over saved scalar receipts, never a fleet-wide
  # Assessment. Latest receipt per producer, not a verified current graph.
  class PortfolioOperations
    LEVELS = {
      0 => "System disruption", 1 => "Artsdata delivery", 2 => "ResourceList discovery",
      3 => "Event identity and lifecycle", 4 => "Publication-critical Statements",
      5 => "Other Statements", 6 => "Other operational findings"
    }.freeze

    def self.call(websites:, days: 30, as_of: Time.current)
      new(websites, days, as_of).call
    end

    def initialize(websites, days, as_of)
      raise ArgumentError, "Unsupported reporting window" unless ArtsdataAccounting::DAYS.include?(days)
      @sites = websites.reject { |site| site.test_copy_of_website_id.present? || site.seedurl.blank? }
      @ids = @sites.map(&:id)
      @days, @as_of = days, as_of
      @routes = Rails.application.routes.url_helpers
    end

    def call
      collections = latest(ResourceListRefreshRun.all)
      cycles = latest(Distillator::RefreshCycle.all,
        Arel.sql("CASE WHEN error_message LIKE 'Export requires review%' THEN true ELSE false END"))
      lifecycle = latest(EventLifecycleRun.where(mode: "apply"))
      callbacks = latest_delivery_callbacks
      blocked = MonitoringIssue.open_issues.where(seedurl: @sites.map(&:seedurl), kind: "blocked_fetch").group(:seedurl).count(:id)
      findings = @sites.flat_map do |site|
        rows = []
        client = Distillator::Cohorts::Matcher.match?(site, "client_sites")
        add = ->(priority, code, state, summary, at, path) do
          rows << { priority: priority, code: code, state: state, summary: summary, observed_at: at,
            website_id: site.id, website_name: site.name, client: client, path: path }
        end
        callbacks.fetch(site.seedurl, []).each do |id, at, evidence|
          stage, outcome = evidence.values_at(:stage, :outcome)
          next unless (stage == "import_callback" && outcome == "not_confirmed") ||
            (stage == "post_import_callback" && outcome == "failed")
          add.call(1, stage, "danger", stage == "import_callback" ?
            "Latest import acceptance not confirmed (recorded callback)." : "Latest post-import callback reports failure.",
            at, @routes.message_path(id))
        end
        if (cycle = cycles[site.id])
          _website_id, _id, state, at, export_failure = cycle
          if state == "failed" && export_failure
            add.call(1, "scheduled_export_failed", "danger", "Latest scheduled export failed.", at,
              @routes.website_path(site, anchor: "website-transition-workflow"))
          elsif state.in?(%w[blocked failed])
            add.call(6, "refresh_cycle_attention", "danger", "Latest refresh cycle is #{state}; failure scope needs inspection.", at,
              @routes.website_path(site, anchor: "website-transition-workflow"))
          end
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
        elsif schedule[:scheduling_marker_overdue]
          add.call(6, "schedule_overdue", "caution", "Refresh scheduling marker is overdue; completion is not established.", site.last_refresh, @routes.website_path(site))
        end
        if blocked.fetch(site.seedurl, 0).positive?
          add.call(6, "blocked_fetches", "caution", "#{blocked[site.seedurl]} open monitored fetch-block incidents; serving impact unverified.", nil,
            @routes.monitoring_path(seedurl: site.seedurl))
        end
        rows
      end
      findings.sort_by! { |row| [row[:client] ? 0 : 1, row[:priority], row[:state] == "danger" ? 0 : 1, row[:website_name].to_s, row[:website_id], row[:code]] }
      { basis: "latest_retained_scalar_receipts", as_of: @as_of, days: @days, delivery_from: @as_of - @days.days,
        websites: @sites.size, findings: findings, system_health: "unverified",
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
      Message.where(artifact: @sites.map(&:seedurl), created_at: (@as_of - @days.days)..@as_of)
        .where("message ILIKE ? OR message ILIKE ?", "Artsdata import result:%", "Artsdata post import SPARQLs result:%")
        .order(Arel.sql("artifact, #{stage}, created_at DESC, id DESC"))
        .pluck(Arel.sql("DISTINCT ON (artifact, #{stage}) artifact"), :id, :created_at, :message)
        .each_with_object({}) do |(artifact, id, at, body), out|
          (out[artifact] ||= []) << [id, at, ArtsdataMessage.classify(body)]
        end
    end
  end
end
