# frozen_string_literal: true

module ResourceLists
  # Opt-in Source DSL; never changes saved website configuration. Each show
  # block contains a date, optional doors time and one labelled show time.
  module CogecoRecipe
    DATES_DSL = <<~'DSL'.strip.freeze
      xpath=//ul[contains(concat(' ',normalize-space(@class),' '),' show_times__wrapper ')]
      ;ruby=@page.xpath("//ul[contains(concat(' ',normalize-space(@class),' '),' show_times__wrapper ')]").filter_map { |row|
        values = row.xpath('./li').map { |node| node.text.strip }.reject(&:empty?).reject { |value| value.match?(/\b(?:portes?|doors?)\b/i) }
        next if values.empty?
        times = values.select { |value| value.match?(/\A(?:spectacle|show)\s*:/i) }
        dates = values - times
        raise 'Incomplete or ambiguous Cogeco show date/time' unless dates.one? && times.one?
        raise 'Cogeco date range requires individual performance evidence' if dates.first.match?(/\b(?:du|from|au|to|and|et)\b/i)
        "#{dates.first}, #{times.first.sub(/\A(?:spectacle|show)\s*:\s*/i, '')}"
      }.uniq
    DSL
  end
end
