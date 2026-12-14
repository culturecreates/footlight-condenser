# frozen_string_literal: true

module EventReviews
  # Presentation of existing saved values only. No extraction, reconciliation,
  # applicability policy, image acquisition, or publication decisions.
  class PrimaryContent
    GROUPS = [
      ['title', 'Title', ['Title']], ['photo', 'Photo', ['Photo', 'Image']],
      ['description', 'Description', ['Description']], ['location', 'Location', ['Location', 'VirtualLocation']],
      ['dates', 'Dates', ['Dates']], ['type', 'Type', ['Event type']], ['status', 'Status', ['Event status']],
      ['attendance', 'Attendance', ['Attendance mode']], ['performer', 'Performer', ['Performed by']],
      ['offer', 'AggregateOffer', ['AggregateOffer URL', 'Price', 'Price description', 'AggregateOffer type', 'AggregateOffer note', 'Buy URL']]
    ].freeze
    attr_reader :groups, :secondary

    def self.value_presenter = new(nil)

    def initialize(visual, evidence: {}, assessments: {})
      @visual, @evidence, @assessments = visual, evidence, assessments
      return unless visual
      @requirements = Events::ResourcePublishability.required_fields_by_page(visual.pages)
      configured = visual.page.website.sources.where(selected: true).includes(:property).to_a
      @groups = GROUPS.map do |key, label, labels|
        fields = visual.fields.select do |field|
          row = field[:statement]
          labels.include?(row.source.property.label) && (row.source.language.present? || row.webpage.language.to_s.downcase == visual.page.website.default_language.to_s.downcase)
        end.sort_by do |field|
          row = field[:statement]
          [labels.index(row.source.property.label), row.source.language == visual.page.website.default_language ? 0 : 1, row.id]
        end
        { key: key, label: label, fields: fields, values: fields.group_by { |field| [field[:statement].source.property_id, field[:statement].cache] }.values,
          configured: configured.any? { |source| labels.include?(source.property.label) },
          colors: fields.first&.slice(:color, :background) || (configured.find { |source| labels.include?(source.property.label) }&.then { |source| VisualCapture.colors(source.property_id) }) || { color: '#777', background: '#f4f4f4' },
          required: @requirements.values.any? { |requirements| (requirements.keys & labels).any? } }
      end
      used = groups.flat_map { |group| group[:fields] }
      @secondary = visual.fields - used
    end

    def values(row)
      raw = JSON.parse(row.cache.to_s)
      return [] if raw.nil?
      if ['Location', 'VirtualLocation', 'Performed by', 'Organized by', 'Event type', 'Event status', 'Attendance mode'].include?(row.source.property.label)
        entries = raw.is_a?(Array) && raw.first.is_a?(String) && raw.second.is_a?(String) ? [raw] : raw
        if entries.is_a?(Array) && entries.all? { |entry| entry.is_a?(Array) }
          return entries.filter_map do |entry|
            next if entry.empty?
            names = entry.drop(2).filter_map { |pair| pair.first if pair.is_a?(Array) && pair.size == 2 && pair.first.is_a?(String) }
            raw_name = entry.first.to_s
            next raw_name.presence if names.empty?
            names = names.uniq
            next names.join(' / ') if ['Event status', 'Attendance mode'].include?(row.source.property.label)
            names.any? { |name| name == raw_name || name.start_with?("#{raw_name} ·") } ? names.join(' / ') : "#{names.join(' / ')} (publisher: #{raw_name})"
          end
        end
      end
      case raw
      when Array then raw.flatten.filter_map { |item| item.to_s if item.is_a?(String) || item.is_a?(Numeric) }.reject(&:blank?)
      when Hash then [JSON.generate(raw)]
      else [raw.to_s].reject(&:blank?)
      end
    rescue JSON::ParserError
      row.cache.to_s.strip.present? ? [row.cache.to_s] : []
    end

    def preview_values(group)
      if group[:key] == 'offer' && offer_type(group).present?
        return group[:values].reject { |items| items.first[:statement].source.property.label == 'AggregateOffer type' }
      end
      return group[:values] unless group[:key] == 'location' && group[:values].any? { |items| values(items.first[:statement]).any? }
      group[:values].reject do |items|
        items.all? { |field| values(field[:statement]).empty? && state(field, group) == ['absence', 'Expected alternative absence'] }
      end
    end

    def text(row)
      values(row).map { |value| CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(value)) }.join(' · ')
    end

    def state(field, group)
      row = field[:statement]
      proof = row.fetch_provenance.to_h
      failed = row.status == 'problem' || proof['result'] == 'failed' || (proof['attempt'].is_a?(Hash) && proof['attempt']['result'] == 'failed')
      return ['failure', values(row).any? ? 'Extraction failed · retained value' : 'Extraction failed'] if failed
      document = @evidence[row.id]&.documents&.find { |item| item[:webpage_id] == row.webpage_id }
      return ['unavailable', 'Evidence unavailable'] if document && document[:state] == 'unavailable'
      # A retained primary capture is one document-level warning, shown in the
      # header. Do not repeat it on every field or hide field-specific failures.
      if values(row).empty?
        previous = @assessments[row.id]
        return ['absence', 'Expected absence · reviewed'] if previous&.verdict == 'expected_absence' && previous.evidence_version == @evidence[row.id]&.version
        required = group[:required] && (@requirements.fetch(row.webpage_id, {}).key?(row.source.property.label) ||
          (row.source.property.label == 'VirtualLocation' && @requirements.dig(row.webpage_id, 'Location') == []))
        return ['missing', 'Missing required value'] if required
        return ['absence', 'Expected alternative absence'] if Events::ResourcePublishability::LOCATION_LABELS.include?(row.source.property.label)
        return ['absence', 'Optional absence']
      end
      return ['manual', 'Manual / protected'] if row.manual?
      nil
    end

    def dates(row, grouped: false, details_only: false)
      raw = JSON.parse(row.cache.to_s) rescue nil
      return 'Structured Dates · performance count unknown; inspect full value' if raw.is_a?(Hash)
      entries = values(row)
      return 'No saved Dates' if entries.empty?
      stamps, date_only, unknown = [], [], []
      entries.each do |value|
        if value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
          date_only << Date.iso8601(value)
        elsif value.match?(/\A\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:?\d{2})\z/)
          stamps << Time.iso8601(value)
        else
          unknown << value
        end
      rescue ArgumentError
        unknown << value
      end
      days = (stamps.map(&:to_date) + date_only).sort
      parts = [stamps.size == entries.size ? "#{entries.size} #{entries.size == 1 ? 'performance' : 'performances'}" : "#{entries.size} saved Date entries (#{stamps.size} timed)"]
      parts << (days.first == days.last ? days.first.iso8601 : "#{days.first.iso8601} – #{days.last.iso8601}") if days.any? && !(grouped && stamps.size > 1)
      clocks = stamps.map { |stamp| stamp.strftime(stamp.sec.zero? ? '%H:%M' : '%H:%M:%S') }.uniq.sort
      if grouped && stamps.size > 1
        parts << "#{schedules(row).size} daily schedules"
      elsif clocks.size <= 5
        parts << clocks.join(', ') if clocks.any?
      else
        parts << "#{clocks.size} distinct times, #{clocks.first}–#{clocks.last}; inspect all"
      end
      unusual = stamps.select { |stamp| stamp.hour < 12 || stamp.hour >= 23 || stamp.min % 15 != 0 || stamp.sec != 0 }
        .map { |stamp| stamp.strftime('%H:%M:%S') }.uniq.sort
      parts << "Off-hours / irregular: #{unusual.first(3).join(', ')}#{" (+#{unusual.size - 3} more)" if unusual.size > 3}" if unusual.any?
      offsets = stamps.map { |stamp| stamp.strftime('%:z') }.uniq
      parts << "Offsets #{offsets.join(', ')}" if offsets.many?
      parts << "#{date_only.size} without time" if date_only.any?
      parts << "#{unknown.size} unparsed / timezone unverified" if unknown.any?
      duplicates = entries.size - entries.uniq.size
      parts << "#{duplicates} duplicate #{duplicates == 1 ? 'entry' : 'entries'}" if duplicates.positive?
      (details_only && grouped && stamps.size > 1 ? parts.drop(2) : parts).join(' · ')
    end

    def date_heading(row)
      count = schedules(row).sum { |group| group[:performances] }
      return unless count > 1
      entries = values(row).size
      "#{entries == count ? "#{count} performances" : "#{entries} entries / #{count} timed"} · #{schedules(row).size} daily schedules"
    end

    def thumbnail(row)
      (@evidence[row.id]&.photo_evidence || PhotoEvidence.new(row)).thumbnail
    end

    # Local dates and offsets are preserved. A DST change or duplicate
    # performance is a different daily schedule, never silently coalesced.
    def schedules(row)
      by_day = values(row).filter_map do |value|
        next unless value.match?(/\A\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:?\d{2})\z/)
        Time.iso8601(value)
      rescue ArgumentError
        nil
      end.group_by(&:to_date)
      by_day.group_by do |_day, stamps|
        stamps.map { |stamp| stamp.strftime(stamp.sec.zero? ? '%H:%M %:z' : '%H:%M:%S %:z') }.sort
      end.map do |clocks, days|
        dates = days.map(&:first).sort
        same_month = dates.map { |date| [date.year, date.month] }.uniq.one?
        runs = dates.slice_when { |left, right| right != left + 1 }.map do |run|
          same_month ? (run.one? ? run.first.day.to_s : "#{run.first.day}–#{run.last.day}") : (run.one? ? run.first.iso8601 : "#{run.first.iso8601}–#{run.last.iso8601}")
        end
        range = same_month ? "#{Date::ABBR_MONTHNAMES[dates.first.month]} #{runs.join(', ')}, #{dates.first.year}" : runs.join(', ')
        { days: dates.size, performances: clocks.size * dates.size, dates: runs.join(', '),
          range: range, times: clocks.tally.map { |clock, count| count > 1 ? "#{clock} ×#{count}" : clock }.join(', ') }
      end.sort_by { |group| [-group[:days], group[:dates]] }
    end

    def entities(row)
      raw = JSON.parse(row.cache.to_s) rescue nil
      entries = raw.is_a?(Array) && raw.first.is_a?(String) && raw.second.is_a?(String) ? [raw] : raw
      return values(row).map { |name| entity(name) } unless entries.is_a?(Array) && entries.all? { |item| item.is_a?(Array) }
      entries.flat_map do |entry|
        names = entry.drop(2).filter_map { |pair| pair.first if pair.is_a?(Array) && pair.size == 2 && pair.first.is_a?(String) }.uniq
        next [] if entry.empty?
        names = [entry.first.to_s] if names.empty?
        names.map do |name|
          publisher = entry.first.to_s
          item = entity(name)
          item[:publisher_input] = publisher unless publisher.blank? || publisher == name
          # Only an exact saved-name prefix is separated, not a guessed name
          # derived from a biography. All original strings remain in evidence.
          if publisher.start_with?(name) && publisher.size > name.size + 40
            item[:publisher_metadata] = publisher.delete_prefix(name).strip
          end
          item
        end
      end
    end

    def offer_type(group)
      group[:fields].select { |field| field[:statement].source.property.label == 'AggregateOffer type' }
        .flat_map { |field| values(field[:statement]) }.uniq.select { |value| %w[Paid Free Donation].include?(value) }.join(' / ')
    end

    private

    def entity(name)
      plain = CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(name.to_s))
      { name: plain, suspicious: plain.size > 160 || plain.split.size > 25 || plain.match?(/[.!?]\s+\p{Lu}.*[.!?]/) }
    end
  end
end
