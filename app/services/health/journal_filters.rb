require "date"
require "time"

module Health
  class JournalFilters
    TYPES = {
      "discovery" => "ResourceListRefreshRun", "refresh" => "Distillator::RefreshCycle",
      "lifecycle" => "EventLifecycleRun", "transition_diagnostic" => "Distillator::TransitionRun",
      "saved_diagnostic" => "HealthDiagnosticRun", "rollout" => "Distillator::RolloutEvent",
      "incident" => "MonitoringIssue", "delivery" => "Message", "baseline" => "HealthBaseline",
      "source_checkpoint" => "HealthSourceCheckpoint"
    }.freeze
    ATTENTION = %w[failed blocked stale batch_limit no_progress enqueue_failed imported_with_issues open].freeze
    STATUSES = %w[attention recorded initial_observed running awaiting_dates imported imported_with_issues
      failed building blocked ready exporting exported queued waiting completed stale batch_limit no_progress
      enqueue_failed open resolved].freeze
    CONFIGURATION_KINDS = %w[discovery_configuration lifecycle_configuration transition_scope owned_source_settings].freeze
    KEYS = %i[category status from to configuration before sort direction density].freeze
    SORTS = %w[at category status].freeze

    attr_reader :values, :errors, :from_time, :until_time, :cursor

    def initialize(filters)
      @errors, @values = [], {}
      KEYS.each do |key|
        value = filters[key]
        next if value.nil? || value == ""
        if !value.is_a?(String) || value.size > 200
          @errors << "Invalid #{key} filter."
        else
          @values[key] = value
        end
      end
      @errors << "Unknown operation type." if values[:category] && !TYPES.key?(values[:category])
      @errors << "Unknown recorded state." if values[:status] && !STATUSES.include?(values[:status])
      if values[:configuration]
        kind, digest, extra = values[:configuration].split(":", -1)
        @errors << "Invalid configuration reference." unless !extra && CONFIGURATION_KINDS.include?(kind) && digest.to_s.match?(/\A[0-9a-f]{64}\z/)
      end
      @values[:sort] = values[:sort].presence_in(SORTS) || "at"
      @values[:direction] = values[:direction].presence_in(%w[asc desc]) || "desc"
      @values[:density] = values[:density].presence_in(%w[normal tight]) || "normal"
      from = date(:from)
      to = date(:to)
      @errors << "From date must not be after To date." if from && to && from > to
      @from_time = local_day(from) if from
      @until_time = local_day(to + 1) if to
      parse_cursor if values[:before]
    end

    def valid? = errors.empty?
    def category?(category) = !values[:category] || values[:category] == category
    def sort = values.fetch(:sort)
    def direction = values.fetch(:direction)
    def descending? = direction == "desc"

    def statuses
      return unless values[:status]
      values[:status] == "attention" ? ATTENTION : [values[:status]]
    end

    def sort_key(row)
      tail = [row.fetch(:at), row.fetch(:receipt_type), row.fetch(:receipt_id)]
      sort == "at" ? tail : [row.fetch(sort.to_sym), *tail]
    end

    def cursor_for(row)
      [sort, direction, (row.fetch(sort.to_sym) unless sort == "at"), row.fetch(:at).getutc.iso8601(6),
        row.fetch(:receipt_type), row.fetch(:receipt_id)].join("|")
    end

    private

    def date(key)
      return unless values[key]
      raise ArgumentError unless values[key].match?(/\A\d{4}-\d{2}-\d{2}\z/)
      value = Date.iso8601(values[key])
      raise ArgumentError unless value.year.between?(1, 9998)
      value
    rescue ArgumentError
      @errors << "Invalid #{key} date."
      nil
    end

    def local_day(value)
      Time.zone.local(value.year, value.month, value.day)
    end

    def parse_cursor
      order, dir, primary, stamp, type, id, extra = values.fetch(:before).split("|", -1)
      valid_primary = case sort
      when "at" then primary == ""
      when "category" then TYPES.key?(primary)
      when "status" then STATUSES.include?(primary) && primary != "attention"
      end
      raise ArgumentError if extra || order != sort || dir != direction || !valid_primary ||
        !TYPES.value?(type) || !id.to_s.match?(/\A[1-9]\d{0,17}\z/)
      @cursor = [primary, Time.iso8601(stamp), type, Integer(id)]
    rescue ArgumentError, TypeError
      @errors << "Invalid older-receipts cursor."
    end
  end
end
