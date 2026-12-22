# frozen_string_literal: true

# Phase II/III-compatible saved-evidence capture, before and after an explicitly
# authorized refresh-only campaign. Run via a staging Rails runner on stdin.
require "json"
require "digest"

abort "Not staging" unless Distillator::TransitionRuntime.staging?
abort "External publication enabled" if Distillator::PublicationPolicy.production_environment?
connection = ActiveRecord::Base.connection
abort "Unexpected database" unless connection.select_value("SELECT current_database()") == "d58mkl58dh1jp7"
abort "Existing transaction" if connection.transaction_open?

snapshot = ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  connection.execute("SET TRANSACTION READ ONLY")
  connection.execute("SET LOCAL statement_timeout = '30s'")
  abort "Read-only guard failed" unless connection.select_value("SHOW transaction_read_only") == "on"
  now = Time.current
  sites = Health::PortfolioScope.select(Website.order(:id).to_a)
  ids = sites.map(&:id)
  lists = Distillator::TransitionEventInventory.list_pages(ids).order(:id).to_a
  lists_by_target = lists.group_by { |p| p.discovery_target_website_id || p.website_id }
  inventories = Distillator::WebsiteInventoryFreshness.for_websites(ids, as_of: now, diagnostics: true)
  refreshes = Health::RefreshObservation.for_websites(sites, as_of: now)
  observations = if defined?(Health::ResourceListObservation)
    Health::ResourceListObservation.for_websites(sites, as_of: now, inventories: inventories, refreshes: refreshes)
  else
    {}
  end
  cycles = Distillator::RefreshCycle.where(website_id: ids).where("created_at <= ?", now)
  open_cycles = cycles.where(status: Distillator::RefreshCycle::OPEN).order(:id).to_a.group_by(&:website_id)
  latest_refresh = cycles.where(operation_kind: "refresh_only").select(Arel.sql("DISTINCT ON (website_id) distillator_refresh_cycles.*"))
    .order(Arel.sql("website_id, id DESC")).index_by(&:website_id)
  tracked = Distillator::RefreshTask.where(cycle_id: latest_refresh.values.map(&:id))
    .order(:id).to_a.group_by(&:cycle_id)
  selected = Statement.joins(:webpage, source: :property).where(webpage_id: lists.map(&:id), selected_individual: true)
    .where("sources.website_id = webpages.website_id")
    .where(properties: { label: ["RDF Class", "URI List", "Webpage URL List", "Pairing Key List"] })
    .includes(source: :property).order(:id).to_a.group_by(&:webpage_id)
  collection_runs = ResourceListRefreshRun.where(website_id: ids, created_at: ..now)
    .select(Arel.sql("DISTINCT ON (website_id) resource_list_refresh_runs.*"))
    .order(Arel.sql("website_id, id DESC")).index_by(&:website_id)
  class_names = RdfsClass.pluck(:name)
  safe_array = ->(raw) do
    parsed = JSON.parse(raw.to_s)
    parsed if parsed.is_a?(Array) && parsed.all? { |value| value.is_a?(String) && value.present? }
  rescue JSON::ParserError
    nil
  end
  digest = ->(values) { Digest::SHA256.hexdigest(JSON.generate(values.uniq.sort)) if values }
  task_fields = ->(task) do
    args = task.job_payload["arguments"]
    page_id = args.first if task.job_class.in?(%w[RefreshWebpageJob AddWebpagesJob]) && args.is_a?(Array) && args.first.is_a?(Integer)
    { id: task.id, job: task.job_class, state: task.status, webpage_id: page_id,
      lifecycle_run_id: (args.first if task.job_class == "StoredEventLifecycleJob" && args.is_a?(Array) && args.first.is_a?(Integer)),
      scope: (args[1] if task.job_class == "RefreshWebpageJob" && args.is_a?(Array) && args[1] == "resource_list"),
      updated_at: task.updated_at, completed_at: task.completed_at,
      recorded_error_present: task.error_message.present?, retry_at: task.retry_at }
  end

  rows = sites.map do |site|
    cycle = latest_refresh[site.id]
    tasks = tracked.fetch(cycle&.id, [])
    inventory = inventories.fetch(site.id)
    readiness = Array(inventory[:lists]).index_by { |row| row[:webpage_id] }
    plan = site.resource_list_refresh_plan.to_h
    coordinated = site.coordinated_resource_list_refresh?
    configured = lists_by_target.fetch(site.id, [])
    saved_event_urls = []
    observed_event_urls = []
    page_rows = configured.map do |page|
      statements = selected.fetch(page.id, [])
      declaration = ResourceLists::DiscoveryClass.resolve(statements.select { |s| s.source.property.label == "RDF Class" },
        website_id: page.website_id, class_names: class_names)
      diagnostics = readiness.fetch(page.id, {})
      url_rows = statements.select { |s| s.source.property.label == "Webpage URL List" }
      uri_rows = statements.select { |s| s.source.property.label == "URI List" }
      urls = safe_array.call(url_rows.first.cache) if url_rows.one?
      uris = safe_array.call(uri_rows.first.cache) if uri_rows.one?
      is_event = declaration.reason.nil? && declaration.class_name == "Event"
      active = !coordinated || !is_event || site.active_resource_list_language?(page.language)
      if is_event && active
        saved_event_urls.concat(urls || [])
        if diagnostics[:status] == "event" && diagnostics.dig(:extraction, :state) == :verified && urls && uris && urls.size == uris.size
          observed_event_urls.concat(urls)
        end
      end
      root_tasks = tasks.select { |t| t.job_class == "RefreshWebpageJob" && t.job_payload["arguments"].is_a?(Array) &&
        t.job_payload["arguments"][0] == page.id && t.job_payload["arguments"][1] == "resource_list" }
      { webpage_id: page.id, owner_website_id: page.website_id, language: page.language,
        configured_class: declaration.class_name, class_reason: declaration.reason,
        active_for_discovery: active, configured_mode: (coordinated ? plan.fetch(page.id.to_s, {}).to_h["mode"] || "dsl" : "static"),
        url_statement_count: url_rows.size, uri_statement_count: uri_rows.size,
        saved_url_count: urls&.size, saved_unique_url_count: urls&.uniq&.size, saved_uri_count: uris&.size,
        saved_url_digest: digest.call(urls), saved_uri_digest: digest.call(uris),
        readiness: diagnostics.slice(:status, :health, :reason, :next_action, :pagination, :reconciliation),
        extraction_state: diagnostics.dig(:extraction, :state),
        latest_attempt_failed: diagnostics.dig(:extraction, :latest_attempt_failed),
        root_tasks: root_tasks.map(&task_fields),
        statements: statements.map do |s|
          provenance = s.fetch_provenance.to_h
          { id: s.id, source_id: s.source_id, property_id: s.source.property_id, property: s.source.property.label,
            manual: s.manual?, selected_source_default: s.source.selected?, status: s.status,
            saved_at: s.cache_refreshed, latest_attempt_at: provenance.dig("attempt", "recorded_at"),
            latest_attempt_result: provenance.dig("attempt", "result"), primary_result: provenance.dig("attempt", "primary", "result"),
            primary_backend: provenance.dig("attempt", "primary", "backend"),
            primary_body_fingerprint: provenance.dig("attempt", "primary", "fingerprint") }
        end }
    end
    collection = collection_runs[site.id]
    capture = collection&.details&.dig("snapshot")
    captured_pages = Array(capture&.dig("pages")).select { |p| p.is_a?(Hash) }
    collection_summary = if collection
      { id: collection.id, status: collection.status, created_at: collection.created_at, completed_at: collection.completed_at,
        snapshot_status: capture&.dig("status"), configuration_digest: capture&.dig("configuration_digest"),
        candidate_count: (capture["candidates"].size if capture&.dig("candidates").is_a?(Array)),
        captured_pages: captured_pages.map do |p|
          values = p.dig("results", "Webpage URL List", "values")
          values = nil unless values.is_a?(Array) && values.all? { |v| v.is_a?(String) }
          { webpage_id: p["webpage_id"], capture_index: p["capture_index"], language: p["language"], status: p["status"],
            url_count: values&.size, url_digest: digest.call(values), url_extraction: p.dig("results", "Webpage URL List", "status") }
        end }
    end
    { website_id: site.id, name: site.name, seedurl: site.seedurl, mode: site.distillator_mode,
      client: site.business_client?, business_importance: site.business_importance, coordinated: coordinated,
      configured_resource_lists: configured.size, active_resource_lists: page_rows.count { |p| p[:active_for_discovery] },
      configured_event_lists: page_rows.count { |p| p[:configured_class] == "Event" && p[:active_for_discovery] },
      inventory: inventory.slice(:status, :verified_list_refresh_at, :empty_list_pages, :pending_import, :unpublishable_urls_count, :selected_event_urls_missing),
      saved_distinct_event_urls: saved_event_urls.uniq.size, saved_event_url_digest: digest.call(saved_event_urls),
      observed_distinct_event_urls: observed_event_urls.uniq.size,
      observed_url_count_basis: "verified retained list evidence only; partial coverage possible",
      refresh: refreshes.fetch(site.id),
      resource_list_observation: observations[site.id],
      open_cycles: open_cycles.fetch(site.id, []).map { |c| { id: c.id, kind: c.operation_kind, status: c.status, stage: c.refresh_stage, updated_at: c.updated_at } },
      latest_refresh_only: cycle && { id: cycle.id, status: cycle.status, stage: cycle.refresh_stage, created_at: cycle.created_at,
        completed_at: cycle.completed_at, task_counts: tasks.group_by(&:status).transform_values(&:size),
        outstanding_or_issue_tasks: tasks.reject { |t| t.status == "succeeded" }.map(&task_fields) },
      latest_coordinated_collection: collection_summary, resource_lists: page_rows }
  end
  { captured_at: now.iso8601(6), environment: Rails.env.to_s, database: "d58mkl58dh1jp7",
    scope: "active operational Websites, including Websites without lists; inactive and QA/template populations excluded",
    website_count: rows.size, configured_resource_lists: lists.size,
    open_cycle_count: rows.sum { |row| row[:open_cycles].size },
    websites_with_lists: rows.count { |row| row[:configured_resource_lists].positive? },
    websites: rows,
    limitations: ["Saved values and task receipts are not fresh publisher verification.",
      "Ordinary and coordinated captures differ; compare only corresponding scopes and current configuration.",
      "A zero observed URL count with incomplete evidence is not an empty calendar.",
      "No fetch, import, retry, publication or database writes performed."] }
end
puts JSON.pretty_generate(snapshot.as_json)
