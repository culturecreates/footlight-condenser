# frozen_string_literal: true

module EventReviews
  # Finishing aid, not quality certification. Reference cohorts stay separate
  # per Source/language, exclude manual and failed values, and precede paging.
  class Patterns
    MIN_SAMPLE = 5

    def self.exclusion(row, available: true)
      return :manual if row.manual?
      provenance = row.fetch_provenance.to_h
      return :failed_extraction if row.status == 'problem' || provenance['result'] == 'failed' ||
        (provenance['attempt'].is_a?(Hash) && provenance['attempt']['result'] == 'failed')
      return :unavailable_evidence unless available
      :malformed_structure if measure(row).nil?
    end

    def self.measure(row)
      provenance = row.fetch_provenance.to_h
      return if row.manual? || row.status == 'problem' || provenance['result'] == 'failed' ||
        (provenance['attempt'].is_a?(Hash) && provenance['attempt']['result'] == 'failed')
      text = row.cache.to_s.strip
      return { count: 0, length: 0 } if text.empty?
      begin
        value = JSON.parse(text)
      rescue JSON::ParserError
        return if text.start_with?('[', '{')
        value = text
      end
      values = case value
      when Array
        if row.source.property.value_datatype == 'xsd:anyURI' && value.first.is_a?(String) && value[1].is_a?(String)
          [value]
        else value.reject { |item| !content_present?(item) }
        end
      when Hash then return
      when NilClass then []
      else value.to_s.strip.empty? ? [] : [value]
      end
      metrics = { count: values.size, length: values.map { |item| item.is_a?(String) ? item : JSON.generate(item) }.join(' ').length }
      if row.source.property.label == 'Price' && text.match?(/\A\d+(?:\.\d+)?\z/)
        number = Float(text)
        metrics[:number] = number if number.finite?
      end
      metrics
    end

    def self.call(statements, required: nil, available: nil, expected_absence: nil)
      required ||= ->(row) { Events::ResourcePublishability::REQUIRED_LABELS.include?(row.source.property.label) }
      available ||= ->(_row) { true } # Direct metric callers may supply saved-value evidence only.
      expected_absence ||= ->(_row) { false }
      details = Hash.new { |hash, key| hash[key] = {} }
      observations = []
      findings = Hash.new { |hash, key| hash[key] = [] }
      cohorts = statements.group_by { |row| [row.source_id, row.source.language.presence || row.webpage.language] }.map do |(source_id, language), group|
        exclusions = Hash.new(0)
        measured = group.filter_map do |row|
          cause = exclusion(row, available: available.call(row))
          if cause
            exclusions[cause] += 1
            next
          end
          [row, measure(row)]
        end
        counts = measured.map { |_, metrics| metrics[:count] }.sort
        lengths = measured.map { |_, metrics| metrics[:length] }.sort
        mean = counts.any? ? counts.sum.to_f / counts.size : nil
        sigma = mean && Math.sqrt(counts.sum { |value| (value - mean)**2 } / counts.size)
        median = counts.any? && percentile(counts, 0.5)
        q1, q3 = counts.any? ? [percentile(counts, 0.25), percentile(counts, 0.75)] : [nil, nil]
        upper = q3 && [q3 + 1.5 * (q3 - q1), median + 1].max
        length_median = lengths.any? && percentile(lengths, 0.5)
        mad = lengths.any? && percentile(lengths.map { |value| (value - length_median).abs }.sort, 0.5)
        numbers = measured.filter_map { |_, metrics| metrics[:number] }.sort
        price_upper = if numbers.size >= MIN_SAMPLE
          [percentile(numbers, 0.5) * 3, percentile(numbers, 0.75) + 1.5 * (percentile(numbers, 0.75) - percentile(numbers, 0.25))].max
        end
        repeated = measured.group_by { |row, _| row.cache.to_s.squish }
        dominant = repeated.values.max_by(&:size)
        repeated_text = %w[Title Description].include?(group.first.source.property.label) && measured.size >= MIN_SAMPLE &&
          dominant.size >= (measured.size * 0.8).ceil && dominant.map { |row, _| row.webpage.rdf_uri }.uniq.size >= 3 && dominant.first.first.cache.to_s.length >= 12
        empty = measured.select { |_, metrics| metrics[:count].zero? }
        systemic_empty = measured.any? && empty.size == measured.size
        if systemic_empty
          needed = empty.select { |row, _| required.call(row) }
          observations << { kind: needed.any? ? 'uniform_empty_required' : 'uniform_empty_optional', source_id: source_id,
            property: group.first.source.property.label, language: language, event_count: event_count(empty),
            required_event_count: event_count(needed), measured: measured.size, excluded: exclusions.values.sum }
        end
        if repeated_text
          observations << { kind: 'repeated_text', source_id: source_id, property: group.first.source.property.label,
            language: language, event_count: event_count(dominant), measured: measured.size, excluded: exclusions.values.sum }
        end
        measured.each do |row, metrics|
          reasons = []
          if counts.size >= MIN_SAMPLE && metrics[:count].zero? && !systemic_empty && !expected_absence.call(row) &&
              measured.count { |_, value| value[:count].positive? } >= (measured.size * 0.8).ceil
            reasons << 'Empty saved value where comparable Events normally contain this Property'
          end
          if counts.size >= MIN_SAMPLE && metrics[:count].positive?
            count_proofs = []
            count_proofs << "Above robust upper fence #{upper.round(2)}" if metrics[:count] > upper
            count_proofs << 'Value count outside mean ± 2σ' if sigma.positive? && (metrics[:count] - mean).abs > 2 * sigma
            if count_proofs.any?
              reasons << (metrics[:count] > upper ? "Unusually many values: #{metrics[:count]}" : "Unusual value count: #{metrics[:count]}")
              details[row.id]['value_count'] = count_proofs
            end
            if metrics[:length] > [length_median + 6 * mad, length_median * 3, 200].max
              if count_proofs.any?
                details[row.id]['value_count'] << 'Saved content length also exceeds the robust length boundary'
              else
                reasons << 'Unusually long saved content'
              end
            end
            reasons << 'Unusually short saved description' if row.source.property.label == 'Description' && length_median >= 200 && metrics[:length].positive? && metrics[:length] < [length_median / 4, length_median - 6 * mad].min
            reasons << 'Extreme saved price compared with this Source cohort; verify currency and offer scope' if price_upper && metrics[:number] && metrics[:number] > price_upper
          end
          reasons.each { |reason| findings[row.id] << reason }
        end
        { source_id: source_id, property: group.first.source.property.label, language: language,
          measured: counts.size, excluded: group.size - counts.size, exclusions: exclusions.to_h, event_count: event_count(measured), mean: mean, sigma: sigma,
          median: median, typical: q1 && [q1, q3], robust_upper: upper,
          distinct_saved_values: repeated.size, most_common_count: dominant&.size || 0,
          empty_event_count: event_count(empty), nonempty_event_count: event_count(measured - empty),
          systemic_empty: systemic_empty, statistics_available: counts.size >= MIN_SAMPLE }
      end
      observations.sort_by! { |item| [item[:kind] == 'uniform_empty_required' ? 0 : item[:kind] == 'repeated_text' ? 1 : 2, -item[:event_count], item[:source_id], item[:language].to_s] }
      { findings: findings, cohorts: cohorts, details: details, observations: observations }
    end

    # Empty nested extraction wrappers such as [[]] contain no value. Preserve
    # nonempty entity tuples as one entry rather than flattening their fields.
    def self.content_present?(value)
      case value
      when Array then value.any? { |item| content_present?(item) }
      when NilClass then false
      when String then value.strip.present?
      else true
      end
    end
    private_class_method :content_present?

    def self.event_count(rows)
      rows.map { |row, _| ResourceLists::ReviewedImportManifest.identity(row.webpage.rdf_uri) }.uniq.size
    end
    private_class_method :event_count

    def self.percentile(sorted, fraction)
      index = (sorted.size - 1) * fraction
      low = index.floor
      sorted[low] + (sorted[index.ceil] - sorted[low]) * (index - low)
    end
    private_class_method :percentile
  end
end
