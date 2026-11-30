# frozen_string_literal: true

module ResourceLists
  # Reviewed site recipe, executed through the existing Source DSL. It does not
  # write configuration or make requests. French identity minting stays intact.
  module PlaceDesArtsRecipe
    INDEX_URLS = {
      "fr" => "https://www.placedesarts.com/sitemaps-1-sitemap.xml",
      "en" => "https://www.placedesarts.com/en/sitemaps-1-sitemap.xml"
    }.freeze
    EVENT_SITEMAPS_XPATH = "/*[local-name()='sitemapindex']/*[local-name()='sitemap']/*[local-name()='loc'][contains(text(), '-section-event-')]".freeze
    URL_LIST_DSL = "xpath=//loc".freeze
    FRENCH_URI_DSL = 'xpath=//loc;ruby=$array.map{ |uri| "footlight:placedesarts-com_#{uri.split("/").last}" }'.freeze
    ENGLISH_URI_DSL = <<~'DSL'.strip.freeze
      xpath=//url
      ;ruby=@page.xpath('//url').map { |node|
        french = node.at_xpath("./*[name()='xhtml:link' and @hreflang='fr-ca']/@href")
        url = french ? french.value : node.at_xpath('./loc')&.text
        raise 'Missing sitemap event URL' if url.to_s.empty?
        "footlight:placedesarts-com_#{url.split('/').last}"
      }
    DSL
    ENGLISH_TITLE_DSL = <<~'DSL'.strip.freeze
      xpath=//meta[@property='og:title']/@content
      ;ruby=$array.map { |title| title.sub(/\APlace des Arts\s*\|\s*/, '').sub(/\s*\|.*/, '').strip }
    DSL
    # Extract complete performance rows, excluding header duplicates, related
    # event cards and empty JS templates. No guessed alternating global array.
    DATES_DSL = <<~'DSL'.strip.freeze
      xpath=//*[contains(concat(' ', normalize-space(@class), ' '), ' sb-performance__infos ')]
      ;ruby=@page.xpath("//*[contains(concat(' ', normalize-space(@class), ' '), ' sb-performance__infos ')]").filter_map { |row|
        date = row.at_xpath("./h6[contains(@class, 'sb-performance__date')]")&.text.to_s.strip
        time = row.at_xpath(".//span[@class='hour']")&.text.to_s.strip
        next if date.empty? && time.empty?
        raise 'Incomplete performance date/time row' if date.empty? || time.empty?
        "#{date}, #{time}"
      }
    DSL
    ENGLISH_DATES_DSL = DATES_DSL

    def self.plan(french_list_id:, english_list_id:)
      [french_list_id, english_list_id].to_h do |id|
        [id.to_s, { "mode" => "sitemap_index", "sitemap_xpath" => EVENT_SITEMAPS_XPATH, "max_pages" => 10 }]
      end
    end
  end
end
