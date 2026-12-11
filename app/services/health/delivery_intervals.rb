# frozen_string_literal: true

module Health
  # Chronological intervals over retained successful import callback times.
  # These are not RefreshCycles or verified dataset histories. Callback times
  # can coincide; a single boundary then contains all successful receipts at
  # that timestamp. Other callback stages stay chronological and unassigned.
  class DeliveryIntervals
    PAGE_SIZE = 5
    MAX_BOUNDARY_EXAMPLES = 5

    def self.call(website:, selected: nil, before: nil)
      new(website, selected, before).call
    end

    def initialize(website, selected, before)
      @website, @selected, @before = website, selected.presence, before.presence
      @successes = DeliveryReceipt.successful_imports(website)
    end

    def call
      return invalid("Invalid delivery interval.") unless @selected.nil? || @selected == "open" || valid_id?(@selected)
      return invalid("Invalid older-interval cursor.") if @before && !valid_id?(@before)

      latest = latest_boundary(@successes)
      cursor = boundary_for(@before) if @before
      return invalid("Older-interval boundary is not a recorded successful import for this Website.") if @before && !cursor

      selected = boundary_for(@selected) if @selected && @selected != "open"
      return invalid("Selected interval is not a recorded successful import for this Website.") if @selected && @selected != "open" && !selected

      scope = cursor ? @successes.where("created_at < ?", cursor[:at]) : @successes
      stamps = scope.distinct.order(created_at: :desc).limit(PAGE_SIZE + 1).pluck(:created_at)
      boundaries = stamps.map { |stamp| boundary_at(stamp) }
      intervals = boundaries.first(PAGE_SIZE).each_with_index.map do |boundary, index|
        closed_interval(boundary, boundaries[index + 1])
      end
      open_interval = { key: "open", state: "open", after: latest&.dig(:at), through: nil }
      chosen = if selected
        closed_interval(selected, latest_boundary(@successes.where("created_at < ?", selected[:at])))
      elsif @selected.nil? && cursor && intervals.any?
        intervals.first
      else
        open_interval
      end
      { basis: "retained_successful_import_callback_times", complete_history: false,
        qa: @website.test_copy_of_website_id.present?, open: open_interval, intervals: intervals,
        selected: chosen, window: chosen.slice(:after, :through), before: @before,
        next_before: boundaries.size > PAGE_SIZE ? intervals.last[:key] : nil, errors: [] }
    end

    private

    def valid_id?(value)
      value.is_a?(String) && value.match?(/\A[1-9]\d{0,17}\z/)
    end

    def invalid(message)
      { errors: [message], intervals: [], complete_history: false }
    end

    def latest_boundary(scope)
      stamp = scope.order(created_at: :desc, id: :desc).limit(1).pick(:created_at)
      boundary_at(stamp) if stamp
    end

    def boundary_for(id)
      stamp = @successes.where(id: id).pick(:created_at)
      boundary_at(stamp) if stamp
    end

    def boundary_at(stamp)
      rows = @successes.where(created_at: stamp)
      ids = rows.order(id: :desc).limit(MAX_BOUNDARY_EXAMPLES).pluck(:id)
      { at: stamp, key: ids.first.to_s, message_ids: ids, message_count: rows.count }
    end

    def closed_interval(boundary, previous)
      { key: boundary[:key], state: "import_recorded", after: previous&.dig(:at), through: boundary[:at],
        import_message_ids: boundary[:message_ids], import_message_count: boundary[:message_count] }
    end
  end
end
