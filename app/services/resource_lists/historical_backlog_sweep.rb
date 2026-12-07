# frozen_string_literal: true

module ResourceLists
  # Bounded follow-up to a *completed* ordinary discovery run. It only examines
  # active Event webpages and previously policy-archived pages absent from
  # that run's source inventory; pairing,
  # RDF ownership and selected ResourceList Statements are never changed.
  class HistoricalBacklogSweep
    LIMIT = 50
    MAX_DURATION = 3.minutes
    RETRY_AFTER = 14.days
    SCOPE = "unlisted_active_or_policy_archived_events"
    Result = Data.define(:examined, :archived, :unverified, :failed, :remaining)

    def self.supported?(website)
      website.seedurl == "placedesarts-com" || website.test_copy_of_website&.seedurl == "placedesarts-com"
    end

    def self.call(website:, run:, probe: CachedEventDatesProbe, limit: LIMIT)
      new(website: website, run: run, probe: probe, limit: limit).call
    end

    def initialize(website:, run:, probe:, limit:)
      @website, @run, @probe = website, run, probe
      raise ArgumentError, "Invalid sweep limit" unless limit.is_a?(Integer) && limit.between?(1, LIMIT)
      @limit = limit
    end

    def call
      return nil unless @website.exclude_past_events? && self.class.supported?(@website) &&
        %w[imported imported_with_issues].include?(@run.status)

      # Duplicate Sidekiq deliveries must not run two overlapping live sweeps.
      # This lock is distinct from the main ResourceList importer lock.
      Website.with_connection do |connection|
        key = "hashtextextended(#{connection.quote("historical_backlog:#{@website.id}")}, 0)"
        return nil unless connection.select_value("SELECT pg_try_advisory_lock(#{key})")
        begin
          execute
        ensure
          connection.execute("SELECT pg_advisory_unlock(#{key})")
        end
      end
    end

    private

    def execute
      @website.with_lock do
        # The latest completed inventory is the only authority for identifying
        # absent URLs. Stale runs must not create historical assumptions.
        return nil unless @run.id == @website.resource_list_refresh_runs.order(id: :desc).pick(:id)
        digest = DiscoveryConfiguration.digest(@website)
        snapshot = @run.details["snapshot"]
        return nil unless snapshot && DiscoverySnapshot.digest_for(snapshot) == snapshot["digest"] &&
          snapshot["configuration_digest"] == digest && snapshot["status"].in?(%w[complete_capture no_event_discovery])
        captures = Array(snapshot["pages"])
        # Absence from a feed is only useful after its complete, verified fetch.
        return nil unless captures.any? && captures.all? do |capture|
          fetch = capture["fetch"] || {}
          capture["status"] == "passed" && fetch["result"] == "ok" &&
            fetch["http_status"].to_i.between?(200, 299) && fetch["usage"] == "fetched"
        end
      end

      discovered_urls = Array(@run.details.dig("snapshot", "candidates")).filter_map { |candidate| candidate["discovered_url"] }
      scope = @website.webpages.event_pages.public_source_urls.where.not(url: discovered_urls)
      # Ordinary archived pages are never candidates. Only a past-event
      # exclusion receipt authorizes revisiting a policy-archived URL.
      receipts = @website.resource_list_exclusions.where(reason: "past_event").index_by(&:url)
      pages = scope.active.or(scope.archived.where(url: receipts.keys)).order(:id).to_a
        .select { |page| @website.active_resource_list_language?(page.language) }
      evidence = @website.resource_list_historical_checks.where(webpage_id: pages.map(&:id)).index_by(&:webpage_id)
      # Backlog audit timestamps never alter ResourceListDateEvidence (used by
      # normal imports). Existing receipts keep policy-archived pages on their
      # normal retry schedule; an explicit operator retry bypasses cooldown.
      eligible = pages.reject do |page|
        row = evidence[page.id]
        requested = row && row.evidence.to_h["retry_requested_at"].present?
        next true if !requested && page.archive_date && page.archive_date <= Time.current &&
          receipts[page.url]&.current?(@run.details.dig("snapshot", "configuration_digest"))
        cooldown = row&.status == "archived" ? HistoricalExclusion::RETRY_AFTER : RETRY_AFTER
        row && row.configuration_digest == @run.details.dig("snapshot", "configuration_digest") &&
          row.checked_at > cooldown.ago && !requested
      end.sort_by do |page|
        row = evidence[page.id]
        requested = row && row.evidence.to_h["retry_requested_at"].present?
        [requested ? -1 : (row&.checked_at ? 1 : 0), row&.checked_at || Time.at(0), page.id]
      end

      examined = archived = unverified = failed = 0
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + MAX_DURATION.to_f
      eligible.first(@limit).each do |page|
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        # Every page gets its own savepoint/transaction. A failure never removes
        # another page's evidence or changes any ResourceList.
        begin
          candidate = DiscoverySnapshot::Candidate.new(language: page.language, discovered_url: page.url,
            identity_url: nil, fetch_url: page.url, proposed_rdf_uri: page.rdf_uri, context: {}, observations: [])
          result = @probe.call(website: @website, candidate: candidate)
          raise ArgumentError, "Historical probe returned no usable result" unless
            result && %w[dated undated].include?(result.status.to_s)
          confirmed = HistoricalExclusion.confirmed_past?(result)
          future_dates = result.status.to_s == "dated" &&
            Array(result.dates).any? { |date| Date.iso8601(date.to_s[0, 10]) >= Time.zone.today }
          recovered_id = nil
          @website.with_lock do
            raise "Historical sweep configuration changed" unless @website.exclude_past_events? &&
              @run.id == @website.resource_list_refresh_runs.order(id: :desc).pick(:id) &&
              DiscoveryConfiguration.digest(@website) == @run.details.dig("snapshot", "configuration_digest")
            active = @website.webpages.event_pages.active.exists?(id: page.id)
            receipt = @website.resource_list_exclusions.find_by(url: page.url, reason: "past_event")
            next unless active || (receipt && @website.webpages.event_pages.archived.exists?(id: page.id))
            # Recheck protected or future Dates immediately before archival,
            # not only before waiting for the Website write lock.
            # Do not partially archive an RDF identity if another language
            # still appears in the captured inventory.
            confirmed &&= !@website.webpages.event_pages.where(rdf_uri: page.rdf_uri, url: discovered_urls).exists?
            confirmed &&= !reviewed_or_sibling_future_dates?(page)
            # Commit the archival decision and its separate audit receipt
            # atomically. The importer’s Date-evidence cache is untouched.
            # A verified future Date reverses this policy's archival even if
            # the publisher has not restored the URL to its XML inventory.
            # Missing Dates or merely losing a past marker is not a recovery
            # signal: those cases remain archived and unverified.
            recovered = !active && receipt && future_dates
            @website.resource_list_historical_checks.find_or_initialize_by(webpage_id: page.id)
              .update!(configuration_digest: @run.details.dig("snapshot", "configuration_digest"),
                checked_at: Time.current, status: confirmed ? "archived" : "unverified",
                evidence: { source: "publisher_past_marker", positive: confirmed, language: page.language,
                  recovered_future_dates: !!recovered })
            if confirmed
              HistoricalExclusion.archive!(website: @website, url: page.url, language: page.language,
                digest: @run.details.dig("snapshot", "configuration_digest"), probe: result)
              archived += 1
            else
              if recovered
                page.update!(archive_date: Time.current.next_year)
                receipt.destroy!
                recovered_id = page.id
              end
              unverified += 1
            end
          end
          if recovered_id
            # Fetch the recovered page through the normal extraction workflow
            # so verified future Dates can update its retained Statements.
            # An enqueue failure must not undo an already committed recovery.
            begin
              job = RefreshWebpageJob.perform_later(recovered_id)
              Rails.logger.warn(event: "resource_lists.historical_recovery_refresh_not_queued",
                webpage_id: recovered_id) unless job
            rescue StandardError => error
              Rails.logger.warn(event: "resource_lists.historical_recovery_refresh_enqueue_failed",
                webpage_id: recovered_id, error_class: error.class.name)
            end
          end
          examined += 1
        rescue StandardError => error
          failed += 1
          Rails.logger.warn(event: "resource_lists.historical_backlog_page_failed",
            website_id: @website.id, webpage_id: page.id, error_class: error.class.name)
          # Persist failure timestamps so a broken Dates DSL cannot starve the
          # remaining backlog. Do not treat failure as historical evidence.
          # A failed probe cannot create historical evidence. Back off only if
          # the same completed capture and configuration remain current.
          if @website.exclude_past_events? &&
              @run.id == @website.resource_list_refresh_runs.order(id: :desc).pick(:id) &&
              DiscoveryConfiguration.digest(@website) == @run.details.dig("snapshot", "configuration_digest")
            @website.resource_list_historical_checks.find_or_initialize_by(webpage_id: page.id)
              .update!(configuration_digest: @run.details.dig("snapshot", "configuration_digest"),
                checked_at: Time.current, status: "unavailable",
                evidence: { issue: "evidence_unavailable" })
          end
        end
      end

      # Pending means not yet examined, not the total number of old pages.
      remaining = [eligible.size - examined - failed, 0].max
      result = Result.new(examined: examined, archived: archived, unverified: unverified, failed: failed, remaining: remaining)
      @run.with_lock do
        # The run may already have been superseded; retain its own audit without
        # modifying the new refresh run or any published list.
        @run.update!(details: @run.details.merge("historical_backlog" => result.to_h.stringify_keys.merge(
          "scope" => SCOPE, "completed_at" => Time.current.iso8601(6))))
      end
      result
    end

    def reviewed_or_sibling_future_dates?(page)
      siblings = @website.webpages.event_pages.where(rdf_uri: page.rdf_uri)
      rows = Statement.joins(source: :property).where(webpage_id: siblings.select(:id),
        selected_individual: true, properties: { label: "Dates" }).pluck(:cache, :status, :manual)
      rows.any? do |cache, status, manual|
        parsed = SavedEventDates.parse(cache)
        # A manual Date that cannot be parsed must block archival, as must
        # any saved future Date on a known sibling.
        (manual && (!parsed || !status.in?(%w[ok updated]))) ||
          (parsed && parsed[:date_values].any? { |date| Date.iso8601(date[0, 10]) >= Time.zone.today })
      end
    end
  end
end
