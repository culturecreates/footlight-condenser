module Health
  # Saved evidence only. Does not invoke extraction, reconciliation, fetches or
  # exports. Page scope includes known siblings; Website scope is not a sum of
  # individual webpage publishability percentages.
  class Evidence
    MAX_PAGES = 2_000
    attr_reader :website, :webpage, :as_of, :pages, :groups, :total_pages, :configuration_digest,
      :inventory, :latest_attempt, :last_success, :required_issues, :dates, :current,
      :historical, :unresolved, :pending, :lifecycle_conflicts, :source_diagnostic

    def initialize(website:, webpage: nil, limit: MAX_PAGES, as_of: Time.current)
      @website, @webpage, @as_of = website, webpage, as_of
      raise ArgumentError, "Page belongs to another website" if webpage && webpage.website_id != website.id
      raise ArgumentError, "Event page required" if webpage && webpage.rdfs_class.name != "Event"
      raise ArgumentError, "Invalid assessment limit" unless limit.is_a?(Integer) && limit.between?(1, MAX_PAGES)
      @configuration_digest = ResourceLists::DiscoveryConfiguration.digest(website)
      scope = website.webpages.event_pages
      if webpage
        key = ResourceLists::ReviewedImportManifest.identity(webpage.rdf_uri)
        scope = scope.where(rdf_uri: [key, key.sub("http://kg.footlight.io/resource/", "footlight:")])
      else
        scope = scope.public_source_urls
      end
      @total_pages = scope.count
      @pages = scope.order(:id).limit(limit).to_a
      @groups = pages.group_by { |page| page.resource_list_identity_pending? ? "pending:#{page.id}" : ResourceLists::ReviewedImportManifest.identity(page.rdf_uri) }
      load_selected_dates
      @receipts = website.resource_list_exclusions.where(url: pages.map(&:url)).index_by(&:url)
      @latest_attempt = website.resource_list_refresh_runs.order(id: :desc).first
      @source_diagnostic = ResourceListTestRun.where(website_id: website.id).order(id: :desc).first
      @last_success = website.resource_list_refresh_runs.where(status: %w[imported imported_with_issues]).order(id: :desc).first
      @inventory = read_inventory
      @required_issues = Events::ResourcePublishability.new(website.webpages.event_pages.where(id: pages.map(&:id))).missing_requirements_by_resource
      classify
    end

    # Preserve conservative lifecycle classification. Listed identities with
    # unresolved Dates remain unassessed here; pending identities are separate.
    def temporal_resolution
      keys = groups.keys - pending.keys
      reasons = temporal_reason_groups.transform_values(&:size)
      unresolved_count = reasons.values.sum
      { total: keys.size, resolved: keys.size - unresolved_count, unresolved: unresolved_count,
        pending_identity_groups: pending.size, unresolved_reasons: reasons }
    end

    # Canonical reason membership for the temporal metric and its drill-down.
    # This is not a second Date classifier or a change to lifecycle policy.
    def temporal_reason_groups
      @temporal_reason_groups ||= begin
        keys = groups.keys - pending.keys
        classified = (keys & (current.keys | historical.keys)) - unresolved.keys
        (keys - classified).group_by do |key|
          members = groups.fetch(key)
          if members.any? { |page| @uncertain_date_pages.include?(page.id) }
            "ambiguous_or_unusable_date_evidence"
          elsif performance_values(members).empty?
            "no_usable_saved_dates"
          else
            "saved_dates_without_confirmed_temporal_status"
          end
        end
      end
    end

    def current_resolved
      @current_resolved ||= current.reject { |key, _members| pending.key?(key) }
    end

    # Strictly future saved performances, not merely present in a ResourceList.
    # Reuse the same temporal evidence and pending-identity exclusion as Health.
    def future_resolved
      @future_resolved ||= current_resolved.select { |_key, members| future?(members) }
    end

    def current_requirements
      @current_requirements ||= current_resolved.transform_values { |members| issues_for(members) }
    end

    def complete_sample? = pages.size == total_pages
    def qa? = website.test_copy_of_website_id.present?
    def schedule_observation
      @schedule_observation ||= ScheduleObservation.call(website: website, as_of: as_of)
    end

    def target_seconds = schedule_observation.fetch(:freshness_target_seconds)

    def fresh_inventory?
      inventory && inventory[:comparable] && inventory[:source_verified] && target_seconds &&
        inventory[:observed_at] && inventory[:observed_at] >= as_of - target_seconds
    end

    def expected_urls
      return [] unless inventory

      @expected_urls ||= begin
        future_urls = groups.values.select { |members| future?(members) || members.any? { |page| @uncertain_date_pages.include?(page.id) } }.flatten.map(&:url)
        inventory[:urls] - (past_candidate_urls - future_urls)
      end
    end

    # Acquisition is queried over the full URL population, independent of the
    # Event sample. But past exclusions depend on contradictory Dates and
    # identity siblings; retain partial confidence when that guard is sampled.
    def acquisition_scope_complete?
      return false unless inventory && inventory[:source_verified] && inventory[:comparable]

      complete_sample? || past_candidate_urls.empty?
    end

    def past_candidate_urls
      @past_candidate_urls ||= website.resource_list_exclusions.where(url: inventory[:urls])
        .select { |receipt| past_receipt?(receipt) }.map(&:url).uniq
    end

    def acquired_expected_urls
      # Coverage is acquisition, never circularly filtered through publishability.
      @acquired_expected_urls ||= website.webpages.event_pages.where(url: expected_urls).distinct.pluck(:url)
    end

    def issues_for(members)
      members.flat_map { |page| required_issues.fetch([website.id, page.rdf_uri], []) }.uniq
    end

    def selected_dates(members)
      members.filter_map { |page| dates[page.url]&.fetch(:date_values) }
    end

    def reconciliation_holds
      holds = latest_attempt&.details&.fetch("held_candidates", {}) || {}
      webpage ? holds.slice(*pages.map(&:url)) : holds
    end

    def past_receipt?(receipt)
      receipt && receipt.reason == "past_event" && receipt.current?(configuration_digest, at: as_of) &&
        receipt.checked_at <= as_of + 1.second && receipt.evidence.dig("past_event", "kind") == "site_past_event_marker"
    end

    def source_capture_time(snapshot)
      stamps = Array(snapshot["pages"]).filter_map { |page| page.dig("fetch", "source_fetched_at") }
      return unless stamps.size == Array(snapshot["pages"]).size && stamps.any?
      values = stamps.map { |stamp| Time.iso8601(stamp) }
      values.min if values.any? && values.all? { |stamp| stamp <= as_of + 1.second }
    rescue ArgumentError
      nil
    end

    private

    def load_selected_dates
      # Individual selection remains authoritative even when the Source's
      # template default is off. Do not hide a reviewed future Date behind an
      # obsolete XML/past receipt. Ambiguous rows can prevent history but cannot
      # manufacture independently corroborated bilingual Date evidence.
      rows = Statement.joins(source: :property).where(webpage_id: pages.map(&:id), selected_individual: true,
        properties: { label: "Dates", rdfs_class_id: RdfsClass.where(name: "Event").select(:id) }, sources: { website_id: website.id })
        .pluck(:webpage_id, :cache, :status, :manual)
      @date_candidates = {}
      @uncertain_date_pages = []
      rows.each do |page_id, cache, status, manual|
        parsed = ResourceLists::SavedEventDates.parse(cache)
        meaningful_unknown = !parsed && cache.to_s.strip.present? && !%w[[] null ""].include?(cache.to_s.strip)
        @uncertain_date_pages << page_id if meaningful_unknown || (manual && (!parsed || !status.in?(%w[ok updated])))
        (@date_candidates[page_id] ||= []) << parsed if parsed && status.in?(%w[ok updated])
      end
      @dates = pages.each_with_object({}) do |page, output|
        values = @date_candidates.fetch(page.id, [])
        output[page.url] = values.first if values.one?
      end
    end

    def performance_values(members)
      members.flat_map { |page| @date_candidates.fetch(page.id, []).flat_map { |date| date[:date_values] } }
    end

    def future?(members)
      performance_values(members).any? do |value|
        value.include?("T") ? DateTime.iso8601(value) >= as_of.to_datetime : Date.iso8601(value) > as_of.in_time_zone.to_date
      end
    end

    def current_dates?(members)
      future?(members) || performance_values(members).any? { |value| Date.iso8601(value[0, 10]) >= as_of.in_time_zone.to_date }
    end

    def classify
      @current, @historical, @unresolved, @pending, @lifecycle_conflicts = {}, {}, {}, {}, {}
      listed = inventory && inventory[:comparable] && inventory[:source_verified] ? inventory[:urls] : []
      groups.each do |key, members|
        has_future = future?(members)
        proven_past = members.any? { |page| past_receipt?(@receipts[page.url]) }
        @pending[key] = members if members.any?(&:resource_list_identity_pending?)
        @lifecycle_conflicts[key] = members if has_future && proven_past
        if proven_past && !has_future && members.none? { |page| @uncertain_date_pages.include?(page.id) }
          @historical[key] = members
        elsif current_dates?(members) || members.any? { |page| listed.include?(page.url) }
          @current[key] = members
          @unresolved[key] = members unless has_future
        else
          @unresolved[key] = members
        end
      end
    end

    def read_inventory
      candidates = []
      [website.resource_list_refresh_runs, ResourceListTestRun.where(website_id: website.id)].each do |scope|
        # SQL selects completed captures before the bounded read. A later failed
        # attempt must not erase the last complete observation.
        scope.where.not(completed_at: nil).where("details -> 'snapshot' ->> 'status' = 'complete_capture'")
          .order(completed_at: :desc, id: :desc).limit(5).each do |run|
          next if run.is_a?(ResourceListTestRun) && run.status != "passed"
          snapshot = run.details["snapshot"]
          next unless snapshot["digest"] == ResourceLists::DiscoverySnapshot.digest_for(snapshot)
          stamp = source_capture_time(snapshot)
          verified = Array(snapshot["pages"]).any? && Array(snapshot["pages"]).all? do |page|
            fetch = page["fetch"] || {}
            page["status"] == "passed" && fetch["result"] == "ok" && fetch["http_status"].to_i.between?(200, 299) && fetch["usage"] == "fetched"
          end
          candidates << { run_id: run.id, kind: run.class.name, completed_at: run.completed_at,
            observed_at: stamp, source_verified: verified && stamp.present?,
            comparable: snapshot["configuration_digest"] == configuration_digest,
            urls: Array(snapshot["candidates"]).filter_map { |entry| entry["discovered_url"].presence }.uniq }
        end
      end
      candidates.max_by { |candidate| candidate[:completed_at] }
    end
  end
end
