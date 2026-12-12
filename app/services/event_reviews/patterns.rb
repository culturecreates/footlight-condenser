# frozen_string_literal: true

module EventReviews
  # Finishing aid, not quality certification. Reference cohorts stay separate
  # per Source/language, exclude manual and failed values, and precede paging.
  class Patterns
    MIN_SAMPLE = 5

    def self.measure(row)
      return if row.manual? || row.status == 'problem' || row.fetch_provenance.to_h['result'] == 'failed'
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
      { count: values.size, length: values.map { |item| item.is_a?(String) ? item : JSON.generate(item) }.join(' ').length }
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
        measured.each do |row, metrics|
          reasons = []
          reasons << 'Empty saved value' if metrics[:count].zero?
          if counts.size >= MIN_SAMPLE
            reasons << "Unusually many values: #{metrics[:count]} (robust upper fence #{upper.round(2)})" if metrics[:count] > upper
            reasons << 'Value count outside mean ± 2σ' if sigma.positive? && (metrics[:count] - mean).abs > 2 * sigma
            reasons << 'Unusually long saved content' if metrics[:length] > [length_median + 6 * mad, length_median * 3, 200].max
          end
          reasons.each { |reason| findings[row.id] << reason }
        end
        { source_id: source_id, property: group.first.source.property.label, language: language,
          measured: counts.size, excluded: group.size - counts.size, mean: mean, sigma: sigma,
          median: median, typical: q1 && [q1, q3], robust_upper: upper,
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
