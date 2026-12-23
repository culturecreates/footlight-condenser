# frozen_string_literal: true

module Health
  # A read-only operational projection. Reuse readiness and cycle receipts;
  # never infer publisher completeness, migration admission, or Event eligibility
  # from a successful refresh job. The configured and registered scopes differ.
  module ResourceListObservation
    BASIS = "retained_resource_list_readiness_and_cycle_receipts".freeze
    VERSION = 1

    def self.call(website:, as_of: Time.current, inventory: nil, refresh: nil)
      for_websites([website], as_of: as_of,
        inventories: (inventory && { website.id => inventory }),
        refreshes: (refresh && { website.id => refresh })).fetch(website.id)
    end

    def self.for_websites(websites, as_of:, inventories: nil, refreshes: nil)
      sites = websites.to_a
      ids = sites.map(&:id)
      return {} if ids.empty?

      inventories ||= Distillator::WebsiteInventoryFreshness.for_websites(ids, as_of: as_of, diagnostics: true)
      refreshes ||= RefreshObservation.for_websites(sites, as_of: as_of)
      collections = latest_collections(ids, as_of: as_of)
      sites.to_h do |site|
        [site.id, project(website: site, inventory: inventories.fetch(site.id),
          refresh: refreshes.fetch(site.id), collection: collections[site.id], as_of: as_of)]
      end
    end

    # Keep polling and portfolio navigation compact; the detailed assessment
    # retains individual IDs, paired timestamps, and evidence reasons.
    def self.compact(observation)
      observation&.except(:lists)
    end

    def self.project(website:, inventory:, refresh:, collection:, as_of:)
      pattern = refresh[:discovery_failure_pattern]
      roots = Array(pattern&.fetch(:root_outcomes, nil)).index_by { |row| row[:webpage_id] }
      lists = Array(inventory[:lists]).map do |list|
        list.slice(:webpage_id, :website_id, :configured_class, :status, :reason, :health,
          :refreshed_at, :refresh_completed_at, :contents_digest, :pagination, :virtual_collection).merge(
          fetch: list.fetch(:fetch, {}).slice(:state, :last_success_at, :last_attempt_at, :backend, :attempt_backend),
          extraction: list.fetch(:extraction, {}).slice(:state, :reason, :last_attempt_at,
            :last_success_at, :latest_attempt_failed, :failed_primary_fetch),
          reconciliation: list.fetch(:reconciliation, {}).slice(:state, :discovered, :already_known, :new_urls, :missing_urls, :invalid_urls),
          root: roots[list[:webpage_id]])
      end
      event_lists = lists.select { |list| list[:configured_class] == "Event" }
      verified = event_lists.select { |list| list[:status] == "event" && list.dig(:extraction, :state).to_s == "verified" && list[:refresh_completed_at].present? }
      pairs = verified.map { |list| Time.iso8601(list.fetch(:refresh_completed_at)) }
      failures = lists.count { |list| list.dig(:extraction, :state).to_s == "failed" }
      failed_fetches = lists.count { |list| list.dig(:fetch, :state).to_s == "failed" }
      stale_fetches = lists.count { |list| list.dig(:fetch, :state).to_s == "stale" }
      unknown_classes = lists.count { |list| list[:configured_class].nil? }
      virtual_roots = lists.filter_map { |list| list[:virtual_collection] }
      virtual_summary = virtual_collection_summary(virtual_roots)
      virtual_unverified = virtual_roots.count { |root| root[:inventory_state] != "verified" }
      mismatched = virtual_roots.select { |root| root[:physical_state] == "verified" && root[:inventory_state] == "unverified" }
      virtual_issue = if mismatched.any?
        { code: "virtual_collection_inventory_unverified", priority: 2, state: "caution",
          summary: "#{mismatched.size} virtual JSON collections have verified physical generations but no verified current discovery pair.",
          affected_count: mismatched.size, affected_unit: "ResourceList webpages",
          observed_at: mismatched.filter_map { |root| Time.iso8601(root[:physical_verified_at]) if root[:physical_verified_at] }.max }
      end
      attention_state = if collection&.dig(:status) == "failed" || pattern&.dig(:issue, :state) == "danger"
        "danger"
      elsif pattern&.dig(:issue, :state) == "caution" || failures.positive? || failed_fetches.positive? || stale_fetches.positive? || unknown_classes.positive? ||
          virtual_unverified.positive? || verified.size < event_lists.size || inventory[:pending_import] || collection&.dig(:status).in?(%w[running awaiting_dates])
        "caution"
      elsif verified.any?
        "good"
      else
        "neutral"
      end
      # These are sums over individually qualified lists, not distinct Event
      # identities or proof that all configured/publisher pages were covered.
      discovered = verified.filter_map { |list| list.dig(:reconciliation, :discovered) }
      known = verified.filter_map { |list| list.dig(:reconciliation, :already_known) }
      new_urls = verified.filter_map { |list| list.dig(:reconciliation, :new_urls) }
      { version: VERSION, basis: BASIS, as_of: as_of.iso8601(6), website_id: website.id,
        website_name: website.name, seedurl: website.seedurl, operational_activity: website.operational_status,
        attention_state: attention_state,
        cycle_id: refresh[:cycle_id], cycle_state: refresh[:state],
        configured_list_count: lists.size, event_list_count: event_lists.size,
        non_event_list_count: lists.count { |list| list[:status] == "other_class" },
        unknown_class_count: unknown_classes,
        verified_event_list_count: verified.size,
        event_lists_not_verified: event_lists.size - verified.size,
        failed_list_count: failures, failed_fetch_list_count: failed_fetches, stale_fetch_list_count: stale_fetches,
        readiness_reasons: lists.group_by { |list| list[:reason].to_s }.transform_values(&:size),
        verified_empty_event_list_count: verified.count { |list| list.dig(:reconciliation, :discovered) == 0 },
        latest_verified_pair_at: pairs.max&.utc&.iso8601(6), oldest_verified_pair_at: pairs.min&.utc&.iso8601(6),
        event_inventory_status: inventory[:status],
        pending_import: inventory[:pending_import],
        qualified_url_occurrences: (discovered.sum if verified.any? && discovered.size == verified.size),
        known_url_occurrences: (known.sum if verified.any? && known.size == verified.size),
        new_url_occurrences: (new_urls.sum if verified.any? && new_urls.size == verified.size),
        url_count_basis: "sum of qualified Event list counts; URLs may overlap; not Event identities",
        ordinary_roots: pattern&.slice(:state, :registered_lists, :completed_lists, :failed_lists, :unresolved_lists, :registered_scope_complete),
        issue: pattern&.dig(:issue) || virtual_issue, collection: collection, virtual_collections: virtual_summary,
        publisher_inventory: "unverified", lists: lists }
    end

    # Aggregate only observed generation counts. A configured root without
    # a generation is unknown, not a zero-record inventory.
    def self.virtual_collection_summary(roots)
      return if roots.empty?

      known = roots.select { |root| root[:generation_id] }
      counts = %i[present_count new_count changed_count unchanged_count missing_count reappeared_count].to_h do |key|
        [key, (known.sum { |root| root.fetch(key) } if known.size == roots.size)]
      end
      counts.merge(configured_count: roots.size, generation_count: known.size,
        inventory_verified_count: roots.count { |root| root[:inventory_state] == "verified" },
        latest_physical_verified_at: known.filter_map { |root| root[:physical_verified_at] }.max)
    end
    private_class_method :virtual_collection_summary

    # Never load captured URLs, documents, or reconciliation artifacts into a
    # fleet view. Retain the collection's outcome and its immutable capture counts.
    def self.latest_collections(ids, as_of:)
      snapshot = "details -> 'snapshot'"
      ResourceListRefreshRun.where(website_id: ids, created_at: ..as_of, updated_at: ..as_of)
        .order(Arel.sql("website_id, id DESC"))
        .pluck(Arel.sql("DISTINCT ON (website_id) website_id"), :id, :status, :created_at, :completed_at,
          Arel.sql("#{snapshot} ->> 'status'"), Arel.sql("#{snapshot} ->> 'configuration_digest'"),
          Arel.sql("CASE WHEN jsonb_typeof(#{snapshot} -> 'candidates') = 'array' THEN jsonb_array_length(#{snapshot} -> 'candidates') END"),
          Arel.sql("CASE WHEN jsonb_typeof(#{snapshot} -> 'pages') = 'array' THEN jsonb_array_length(#{snapshot} -> 'pages') END"))
        .to_h do |website_id, id, status, created_at, completed_at, snapshot_status, digest, candidates, pages|
          [website_id, { id: id, status: status, created_at: created_at, completed_at: completed_at,
            snapshot_status: snapshot_status, configuration_digest: digest, candidate_count: candidates, captured_page_count: pages }]
        end
    end
    private_class_method :latest_collections
  end
end
