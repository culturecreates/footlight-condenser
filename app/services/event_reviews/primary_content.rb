# frozen_string_literal: true

require 'base64'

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

    def initialize(visual, evidence: {}, assessments: {})
      @visual, @evidence, @assessments = visual, evidence, assessments
      @requirements = Events::ResourcePublishability.required_fields_by_page(visual.pages)
      configured = visual.page.website.sources.where(selected: true).includes(:property).to_a
      @groups = GROUPS.map do |key, label, labels|
        fields = visual.fields.select { |field| labels.include?(field[:statement].source.property.label) }.sort_by do |field|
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
      if ['Location', 'VirtualLocation', 'Performed by', 'Organized by', 'Event type', 'Event status'].include?(row.source.property.label)
        entries = raw.is_a?(Array) && raw.first.is_a?(String) && raw.second.is_a?(String) ? [raw] : raw
        if entries.is_a?(Array) && entries.all? { |entry| entry.is_a?(Array) }
          return entries.filter_map do |entry|
            next if entry.empty?
            names = entry.drop(2).filter_map { |pair| pair.first if pair.is_a?(Array) && pair.size == 2 && pair.first.is_a?(String) }
            ([entry.first] + names).select { |item| item.is_a?(String) && item.present? }.uniq.join(' · ').presence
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
      return ['unavailable', 'Retained capture · latest attempt failed'] if document && document[:state] == 'retained_failure'
      if values(row).empty?
        previous = @assessments[row.id]
        return ['absence', 'Expected absence · reviewed'] if previous&.verdict == 'expected_absence' && previous.evidence_version == @evidence[row.id]&.version
        return ['missing', 'Missing required value'] if group[:required]
        return ['absence', 'Optional absence']
      end
      return ['manual', 'Manual / protected'] if row.manual?
      nil
    end

    def dates(row)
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
      parts << (days.first == days.last ? days.first.iso8601 : "#{days.first.iso8601} – #{days.last.iso8601}") if days.any?
      clocks = stamps.map { |stamp| stamp.strftime(stamp.sec.zero? ? '%H:%M' : '%H:%M:%S') }.uniq.sort
      if clocks.size <= 5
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
      parts.join(' · ')
    end

    def thumbnail(row)
      values(row).first(3).each do |value|
        return value if inline_raster?(value)
        next unless value.match?(%r{\Ahttps?://}i)
        document = Distillator::CachedDocumentResolver.call(website: row.webpage.website, url: value, wringer: nil, local_only: true)
        next unless document && document.http_response_code.to_i.between?(200, 299) && document.successful_refresh
        data = document.content
        next unless data.is_a?(String) && data.bytesize <= 128_000
        return data if inline_raster?(data)
        bytes = data.b
        mime = if bytes.start_with?("\x89PNG\r\n\x1a\n".b) then 'png'
        elsif bytes.start_with?("\xff\xd8\xff".b) then 'jpeg'
        elsif bytes.start_with?('GIF87a', 'GIF89a') then 'gif'
        elsif bytes.start_with?('RIFF') && bytes.byteslice(8, 4) == 'WEBP' then 'webp'
        end
        return "data:image/#{mime};base64,#{Base64.strict_encode64(bytes)}" if mime
      end
      nil
    rescue Distillator::CachedDocumentResolver::Unavailable
      nil
    end

    private

    def inline_raster?(value)
      value.bytesize < 256_000 && value.match?(%r{\Adata:image/(?:png|jpeg|gif|webp);base64,[A-Za-z0-9+/=\s]+\z}i)
    end
  end
end
