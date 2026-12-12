# frozen_string_literal: true

module EventReviews
  # Finishing aid, not quality certification. Reference cohorts stay separate
  # per Source/language, exclude manual and failed values, and precede paging.
  class Patterns
    MIN_SAMPLE = 5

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
        else value.reject { |item| item.nil? || (item.is_a?(String) && item.strip.empty?) }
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

    def self.call(statements)
      findings = Hash.new { |hash, key| hash[key] = [] }
      cohorts = statements.group_by { |row| [row.source_id, row.source.language.presence || row.webpage.language] }.map do |(source_id, language), group|
        measured = group.filter_map { |row| (metrics = measure(row)) && [row, metrics] }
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
        measured.each do |row, metrics|
          reasons = []
          reasons << 'Empty saved value' if metrics[:count].zero?
          if counts.size >= MIN_SAMPLE
            reasons << "Unusually many values: #{metrics[:count]} (robust upper fence #{upper.round(2)})" if metrics[:count] > upper
            reasons << 'Value count outside mean ± 2σ' if sigma.positive? && (metrics[:count] - mean).abs > 2 * sigma
            reasons << 'Unusually long saved content' if metrics[:length] > [length_median + 6 * mad, length_median * 3, 200].max
            reasons << 'Unusually short saved description' if row.source.property.label == 'Description' && length_median >= 200 && metrics[:length].positive? && metrics[:length] < [length_median / 4, length_median - 6 * mad].min
            reasons << 'Extreme saved price compared with this Source cohort; verify currency and offer scope' if price_upper && metrics[:number] && metrics[:number] > price_upper
            reasons << 'Repeated identical text across unrelated Events; investigate a possible systemic selector problem' if repeated_text && dominant.any? { |member, _| member.id == row.id }
          end
          reasons.each { |reason| findings[row.id] << reason }
        end
        { source_id: source_id, property: group.first.source.property.label, language: language,
          measured: counts.size, excluded: group.size - counts.size, mean: mean, sigma: sigma,
          median: median, typical: q1 && [q1, q3], robust_upper: upper,
          distinct_saved_values: repeated.size, most_common_count: dominant&.size || 0,
          systemic_empty: counts.any? && counts.all?(&:zero?), statistics_available: counts.size >= MIN_SAMPLE }
      end
      { findings: findings, cohorts: cohorts }
    end

    def self.percentile(sorted, fraction)
      index = (sorted.size - 1) * fraction
      low = index.floor
      sorted[low] + (sorted[index.ceil] - sorted[low]) * (index - low)
    end
    private_class_method :percentile
  end
end
