# frozen_string_literal: true

require 'cgi'
require 'time'
require 'bigdecimal'
require 'ripper'

module EventReviews
  # A bounded correspondence aid, not a Ruby/DSL executor. Only literal regular
  # expressions and literal substitutions are recognized. Retained values stay
  # authoritative; unfiltered/approximate candidates are diagnostics, not paint.
  class VisualCorrespondence
    LIMIT = 120
    MONTHS = %w[january february march april may june july august september october november december].freeze
    MONTHS_FR = %w[janvier fevrier mars avril mai juin juillet aout septembre octobre novembre decembre].freeze
    REGEX_LITERAL = %r{/((?:\\.|[^/]){1,800})/([imx]*)}
    FILTER = /\.(select|reject)\s*\{\s*\|(\w+)\|\s*\2\s*=~\s*#{REGEX_LITERAL}\s*\}/
    INCLUDE_FILTER = /\.(select|reject)\s*\{\s*\|(\w+)\|\s*\2\.include\?\s*\(?\s*(['"])([^'"\n]{1,100})\3\s*\)?\s*\}/
    SUBSTITUTE = /\.(gsub|sub)\(\s*#{REGEX_LITERAL}\s*,\s*(['"])((?:\\.|(?!\4).){0,300}?)\4\s*\)/
    attr_reader :retained, :recognitions

    def initialize(row, parsed, page_url:)
      @row, @parsed, @page_url = row, parsed, page_url
      @label = row.source.property.label
      @retained = retained_values(row.cache)
      @recognitions = []
    end

    def call(candidates, steps)
      refined = candidates.map { |item| item.merge(raw_value: item[:value]) }
      steps.select { |step| step.start_with?('ruby=') }.first(20).each do |step|
        expression = step.delete_prefix('ruby=')
        next if expression.bytesize > 2_000 || !literal_pipeline?(expression)
        protected = literal_spans(expression)
        actions = []
        expression.to_enum(:scan, FILTER).each do
          match = Regexp.last_match
          next if protected.any? { |range| range.cover?(match.begin(0)) }
          actions << [match.begin(0), :filter, match.captures]
        end
        expression.to_enum(:scan, INCLUDE_FILTER).each do
          match = Regexp.last_match
          next if protected.any? { |range| range.cover?(match.begin(0)) }
          operation, _variable, _quote, literal = match.captures
          actions << [match.begin(0), :include, [operation, literal]] unless literal.include?('#{')
        end
        expression.to_enum(:scan, SUBSTITUTE).each do
          match = Regexp.last_match
          next if protected.any? { |range| range.cover?(match.begin(0)) }
          actions << [match.begin(0), :substitute, match.captures]
        end
        actions.sort_by(&:first).each do |_, action, values|
          if action == :include
            operation, literal = values
            refined.select! { |item| operation == 'select' ? item[:value].include?(literal) : !item[:value].include?(literal) }
            recognitions << "Literal #{operation} includes #{literal.inspect}"
          elsif action == :filter
            operation, _variable, pattern, flags = values
            regex = literal_regex(pattern, flags)
            next unless regex
            refined.select! { |item| operation == 'select' ? regex.match?(item[:value]) : !regex.match?(item[:value]) }
            recognitions << "Literal #{operation} /#{pattern}/#{flags}"
          else
            operation, pattern, flags, _quote, replacement = values
            next if replacement.include?('#{') || replacement.include?('\\')
            regex = literal_regex(pattern, flags)
            next unless regex
            refined.each { |item| item[:value] = operation == 'gsub' ? item[:value].gsub(regex, replacement) : item[:value].sub(regex, replacement) }
            recognitions << "Literal #{operation} normalization"
          end
        rescue Regexp::TimeoutError
          recognitions << 'Literal regex timed out; no correspondence inferred from that filter'
          refined = []
        end
        if expression.match?(/\A\s*\$array\.first\s*\z/) || guarded_first?(expression)
          refined = refined.first(1)
          recognitions << 'First input'
        end
        if expression.match?(/\A\s*\$array\.uniq\s*\z/)
          refined = refined.uniq { |item| item[:value] }
          recognitions << 'Unique input values'
        end
      end
      @context_candidates = refined
      @rejected_elements = candidates.reject { |item| refined.any? { |kept| kept[:node] == item[:node] } }.map { |item| item[:element] }
      matches = refined.filter_map do |item|
        indices = retained.each_index.select { |index| corresponds?(item[:value], [retained[index]]) }
        if indices.any?
          item.merge(kind: 'direct_input', confidence: recognitions.any? ? 'recognized_filter_and_saved_value' : 'saved_value_match', retained_indices: indices)
        elsif @label == 'Dates' && date_context_match?(item)
          indices = retained.each_index.select { |index| date_context_match?(item, [retained[index]]) }
          item.merge(kind: 'direct_input', confidence: 'local_date_time_context_offset_not_visibly_verified', retained_indices: indices)
        end
      end
      if @label == 'Description' && refined.size > 1 && steps.any? { |step| step.start_with?('ruby=') && step.include?('.join') }
        joined = refined.map { |item| item[:value] }.join(' ')
        indices = retained.each_index.select { |index| corresponds?(joined, [retained[index]]) }
        if indices.any?
          matches = refined.map { |item| item.merge(kind: 'direct_input', confidence: 'joined_inputs_match_saved_value', retained_indices: indices) }
          recognitions << 'Joined input text matches the retained description'
        end
      end
      # Prefer the smallest retained-value inputs, not an ancestor plus every child.
      matches.reject! { |item| matches.any? { |other| other != item && other[:element].ancestors.include?(item[:element]) } }
      corroborating = supplementary_matches(matches)
      selected = (matches + corroborating).uniq { |item| [item[:node].path, item[:kind]] }
      diagnostics = candidates.reject { |candidate| selected.any? { |item| item[:node] == candidate[:node] } }.map do |item|
        { path: item[:node].path, value: item[:value].truncate(500), kind: !refined.any? { |r| r[:node] == item[:node] } ? 'filtered_candidate' : approximate?(item[:value]) ? 'approximate' : 'unfiltered_candidate', confidence: 'not_established_not_highlighted' }
      end
      { matches: selected.first(LIMIT), diagnostics: diagnostics.first(LIMIT), retained: retained, recognitions: recognitions.uniq }
    end

    def self.hidden?(element)
      element.ancestors.to_a.push(element).any? do |parent|
        %w[head script style meta link title source].include?(parent.name) || parent['hidden'] ||
          (parent.name == 'input' && parent['type'].to_s.downcase == 'hidden') || parent['style'].to_s.match?(/display\s*:\s*none|visibility\s*:\s*hidden/i)
      end
    end

    private

    def guarded_first?(expression)
      expression.match?(/\A\s*\$array\.kind_of\?\(Array\)\s*\?\s*\(\s*\$array\.length\s*>\s*0\s*\?\s*\$array\.first\s*:\s*(?:""|'')\s*\)\s*:\s*\$array\s*\z/)
    end

    def literal_pipeline?(expression)
      return false unless expression.lstrip.match?(/\A\[?\s*\$array\b/)
      vars = expression.scan(/\|(\w+)\|/).flatten
      allowed = %w[map select reject gsub sub strip squish uniq first compact join length kind_of? include? Array] + vars
      Ripper.lex(expression).none? do |_position, type, text, _state|
        %i[on_comment on_embexpr_beg].include?(type) ||
          (type == :on_kw && !%w[do end].include?(text)) ||
          (type == :on_op && %w[? && || = == != > < >= <=].include?(text) && !guarded_first?(expression)) ||
          (%i[on_ident on_const].include?(type) && !allowed.include?(text)) || (type == :on_gvar && text != '$array')
      end
    end

    def literal_spans(expression)
      lines = [0]
      expression.each_line { |line| lines << lines.last + line.bytesize }
      Ripper.lex(expression).filter_map do |(line, column), type, text, _state|
        next unless %i[on_tstring_content on_comment].include?(type)
        first = expression.byteslice(0, lines[line - 1] + column).length
        first...(first + text.length)
      end
    end

    def literal_regex(pattern, flags)
      return if pattern.include?('#{') || pattern.bytesize > 800
      options = (flags.include?('i') ? Regexp::IGNORECASE : 0) | (flags.include?('m') ? Regexp::MULTILINE : 0) | (flags.include?('x') ? Regexp::EXTENDED : 0)
      Regexp.new(pattern, options, timeout: 0.005)
    rescue RegexpError
      nil
    end

    def retained_values(cache)
      value = JSON.parse(cache.to_s)
      if %w[Location Performed\ by Organized\ by].include?(@label)
        entries = value.is_a?(Array) && value.first.is_a?(String) ? [value] : value
        return [] unless entries.is_a?(Array)
        return entries.filter_map { |entry| entry.first if entry.is_a?(Array) && entry.first.is_a?(String) }.first(120)
      end
      return [] if value.is_a?(Hash) # Do not invent offer/structured-value semantics.
      Array(value).flatten.select { |item| item.is_a?(String) || item.is_a?(Numeric) }.map(&:to_s).reject(&:blank?).first(120)
    rescue JSON::ParserError
      cache.to_s.strip.present? ? [cache.to_s] : []
    end

    def normalize(value)
      CGI.unescapeHTML(value.to_s).unicode_normalize(:nfkc).gsub(/<[^>]*>/, ' ').gsub(/[\u00a0\u202f]/, ' ').squish.downcase
    end

    def url(value)
      uri = URI.join(@page_url, CGI.unescapeHTML(value.to_s.strip))
      return unless uri.is_a?(URI::HTTP) && uri.host && uri.userinfo.nil?
      uri.host = uri.host.downcase
      uri.to_s.delete_suffix('/')
    rescue URI::InvalidURIError, ArgumentError
      nil
    end

    def corresponds?(value, values = retained)
      return false if retained.empty? || value.blank?
      input = normalize(value)
      values.any? do |saved|
        target = normalize(saved)
        next false if target.blank?
        if %w[Photo Image Facebook\ link Video\ Link Official\ Webpage Buy\ URL].include?(@label)
          a, b = url(value), url(saved)
          a && b && a == b
        elsif @label == 'Price'
          # Numbers are compared only inside structural/price-role candidates.
          target.match?(/\A\d+(?:[.,]\d+)?\z/) && price_numbers(input).include?(BigDecimal(target.tr(',', '.')))
        elsif @label == 'Dates'
          date_correspondence?(value, saved)
        elsif @label == 'Description'
          input == target || (target.length >= 40 && input.include?(target) && input.length <= target.length * 1.5)
        else
          input == target
        end
      end
    end

    def price_numbers(input)
      return [BigDecimal(input.tr(',', '.'))] if input.match?(/\A\d+(?:[.,]\d+)?\z/)
      return [BigDecimal('0')] if input.match?(/\A(?:gratuit|free)\z/i)
      # Currency-adjacent simple amounts only. Ambiguous grouping/ranges remain
      # unmapped instead of interpreting a year or an unrelated bare number.
      return [] if input.match?(/\d[ ,.]\d{3}/)
      input.scan(/(?<![\d.,])(?:cad|usd)?\s*(\d+(?:[.,]\d{1,2})?)\s*(?:\$|cad|usd)(?![[:alpha:]])/i).flatten.map { |number| BigDecimal(number.tr(',', '.')) }
    end

    def approximate?(value)
      input = normalize(value)
      retained.any? do |saved|
        target = normalize(saved)
        next true if input.length >= 8 && target.length >= 8 && (input.include?(target) || target.include?(input))
        next false unless @label == 'Dates'
        date = Time.iso8601(saved) rescue nil
        date && (input.include?(date.strftime('%Y-%m-%d')) || input.include?("#{date.day} #{MONTHS[date.month - 1]} #{date.year}"))
      end
    end

    def date_context_match?(item, values = retained)
      return false if self.class.hidden?(item[:element])
      input = normalize(item[:value]).unicode_normalize(:nfkd).gsub(/\p{Mn}/, '')
      values.any? do |saved|
        stamp = Time.iso8601(saved) rescue nil
        next false unless stamp
        forms = [stamp.strftime('%Y-%m-%d'), "#{stamp.day} #{MONTHS[stamp.month - 1]} #{stamp.year}", "#{stamp.day} #{MONTHS_FR[stamp.month - 1]} #{stamp.year}"]
        clocks = [stamp.strftime('%H:%M'), stamp.strftime('%-Hh%M'), stamp.strftime('%Hh%M')]
        next false unless forms.any? { |form| phrase?(input, form) } || clocks.include?(input)
        item[:element].ancestors.first(3).any? do |parent|
          inputs = @context_candidates.select { |candidate| candidate[:element] == parent || candidate[:element].ancestors.include?(parent) }
          text = inputs.map { |candidate| candidate[:value] }.join(' ')
          text.bytesize <= 2_000 && text.scan(/\b20\d{2}\b/).size == 1 && date_correspondence?(text, saved)
        end
      end
    end

    def phrase?(text, value)
      text.match?(/(?<![[:digit:]])#{Regexp.escape(value)}(?![[:digit:]])/)
    end

    def date_correspondence?(value, saved)
      stamp = Time.iso8601(saved)
      # Exact ISO/UTC values can corroborate structured inputs without running Ruby.
      normalized = normalize(value)
      return true if normalized.include?(saved.downcase) || normalized.include?(stamp.getutc.iso8601.downcase)
      date_forms = [stamp.strftime('%Y-%m-%d'), "#{stamp.day} #{MONTHS[stamp.month - 1]} #{stamp.year}", "#{stamp.day} #{MONTHS_FR[stamp.month - 1]} #{stamp.year}"]
      text = normalized.unicode_normalize(:nfkd).gsub(/\p{Mn}/, '')
      times = [stamp.strftime('%H:%M'), stamp.strftime('%-Hh%M'), stamp.strftime('%Hh%M')]
      date_forms.any? { |form| phrase?(text, form) } && times.any? { |clock| phrase?(text, clock) }
    rescue ArgumentError
      normalize(value) == normalize(saved)
    end

    def supplementary_matches(existing)
      return [] if existing.any? { |item| !self.class.hidden?(item[:element]) }
      return [] if retained.empty? || !%w[Title Description Dates Location Price Photo Image Facebook\ link].include?(@label)
      # Metadata/structured/manual input is not visible content. Search only
      # bounded semantic elements; no body-sized or navigation coincidences.
      visible = @parsed.xpath('//body//text()[normalize-space()]').map(&:parent).uniq
      candidates = visible.select do |element|
        next false if self.class.hidden?(element) || element.text.bytesize > 4_000
        next false if @rejected_elements.any? { |rejected| element == rejected || element.ancestors.include?(rejected) }
        chain = element.ancestors.to_a.push(element)
        next false if chain.any? { |parent| %w[nav header footer aside].include?(parent.name) || parent['class'].to_s.match?(/related|recommend|menu|calendar|list-events|event-card|show-card/i) }
        case @label
        when 'Title' then %w[h1 h2].include?(element.name) || element['itemprop'] == 'name'
        when 'Location' then element.name == 'address' || chain.any? { |parent| [parent['class'], parent['itemprop']].compact.join(' ').match?(/venue|location|address/i) }
        when 'Price' then chain.any? { |parent| [parent['class'], parent['itemprop']].compact.join(' ').match?(/price|prix|tarif/i) }
        when 'Dates' then element.name == 'time' || chain.any? { |parent| parent['class'].to_s.match?(/date|time|hour|schedule|representation/i) }
        when 'Description' then element.text.squish.length >= 40
        else false
        end
      end
      if %w[Photo Image Facebook\ link].include?(@label)
        selector = %w[Photo Image].include?(@label) ? 'img[src],img[data-src],source[data-srcset]' : 'a[href]'
        candidates += @parsed.css(selector).to_a.reject do |element|
          self.class.hidden?(element) || @rejected_elements.any? { |rejected| element == rejected || element.ancestors.include?(rejected) } ||
            element.ancestors.to_a.push(element).any? { |parent| %w[nav header footer aside].include?(parent.name) || parent['class'].to_s.match?(/related|recommend|menu|calendar|list-events|event-card|show-card/i) }
        end
      end
      found = candidates.first(2_000).filter_map do |element|
        next if existing.any? { |item| item[:element] == element }
        values = %w[Photo Image Facebook\ link].include?(@label) ? element.attribute_nodes.map(&:value) : [element.text]
        indices = retained.each_index.select { |index| values.any? { |value| corresponds?(value, [retained[index]]) } }
        next if indices.empty?
        { node: element, element: element, value: element.text.truncate(500), kind: 'corroborating_visible', confidence: 'saved_value_match_not_extraction_proof', retained_indices: indices }
      end
      found.reject { |item| found.any? { |other| other != item && other[:element].ancestors.include?(item[:element]) } }.first(20)
    end
  end
end
