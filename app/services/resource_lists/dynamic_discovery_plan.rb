# frozen_string_literal: true

require_relative "numbered_page_url"

module ResourceLists
  # Explicit, run-scoped configuration. No guessed pages, selectors or terminal
  # conditions. Stored with the diagnostic request, not in legacy Source DSL.
  class DynamicDiscoveryPlan
    Invalid = Class.new(ArgumentError)
    MAX_PAGES = 50
    MAX_TOTAL_PAGES = 100
    MAX_BYTES = 16_384
    KEYS = %w[mode sitemap_xpath next_xpath terminal_xpath page_parameter max_pages].freeze
    attr_reader :lists, :pages

    def self.parse(website:, raw:)
      raise Invalid, "Dynamic discovery configuration exceeds #{MAX_BYTES} bytes" if
        raw.is_a?(String) && raw.bytesize > MAX_BYTES
      data = raw.is_a?(String) ? JSON.parse(raw) : raw
      new(website: website, data: data)
    rescue JSON::ParserError
      raise Invalid, "Dynamic discovery configuration must be a JSON object"
    end

    def initialize(website:, data:)
      raise Invalid, "Dynamic discovery configuration must be a bounded JSON object" unless
        data.is_a?(Hash) && JSON.generate(data).bytesize <= MAX_BYTES
      @pages = Distillator::TransitionEventInventory.list_pages(website.id).includes(:website).order(:id).to_a
      relevant_ids = @pages.map { |page| page.id.to_s }
      @pages.select! { |page| DiscoveryClass.coordinated_event_list?(page) }
      language_mode = data.fetch("__language_mode", "all")
      raise Invalid, "Unknown ResourceList language mode" unless Website::RESOURCE_LIST_LANGUAGE_MODES.include?(language_mode)
      pairing_mode = data.fetch("__pairing_mode", website.resource_list_pairing_mode)
      raise Invalid, "Unknown pairing correspondence" unless Website::RESOURCE_LIST_PAIRING_MODES.include?(pairing_mode)
      configs = data.except("__language_mode", "__pairing_mode")
      raise Invalid, "Expected 1–#{GroupTest::MAX_LISTS} relevant ResourceLists" unless
        @pages.size.between?(1, GroupTest::MAX_LISTS)
      raise Invalid, "Collection settings refer to an unknown ResourceList" unless
        (configs.keys - relevant_ids).empty?

      @lists = @pages.to_h do |page|
        config = configs.fetch(page.id.to_s, { "mode" => "dsl" })
        unless config.is_a?(Hash) && (config.keys - KEYS).empty?
          raise Invalid, "Unknown dynamic discovery settings for ResourceList ##{page.id}"
        end
        mode = config.fetch("mode", "numbered")
        raise Invalid, "Unknown discovery mode" unless %w[dsl numbered single sitemap_index].include?(mode)
        if mode == "dsl"
          raise Invalid, "DSL collection needs no traversal settings" unless (config.keys - %w[mode]).empty?
          next [page.id.to_s, { "mode" => "dsl", "max_pages" => 1 }]
        end
        if mode != "numbered"
          allowed = mode == "single" ? %w[mode max_pages] : %w[mode sitemap_xpath max_pages]
          raise Invalid, "Unexpected #{mode} settings" if (config.keys - allowed).any?
          uri = URI.parse(page.url)
          raise Invalid, "Expected HTTPS ResourceList" unless uri.scheme == "https" && uri.host && !uri.userinfo && !uri.fragment
          count = mode == "single" ? 1 : config.fetch("max_pages", 20)
          raise Invalid, "Invalid page budget" unless count.is_a?(Integer) && count.between?(1, MAX_PAGES)
          selector = config.fetch("sitemap_xpath", "/*[local-name()='sitemapindex']/*[local-name()='sitemap']/*[local-name()='loc']")
          raise Invalid, "Invalid sitemap XPath" unless selector.is_a?(String) && selector.bytesize.between?(1, 1000) &&
            Nokogiri::XML("").xpath(selector).is_a?(Nokogiri::XML::NodeSet)
          normalized = config.merge("max_pages" => count)
          normalized["sitemap_xpath"] = selector if mode == "sitemap_index"
          next [page.id.to_s, normalized]
        end
        %w[next_xpath terminal_xpath].each do |key|
          value = config[key]
          raise Invalid, "#{key} must be an explicit XPath (max 1000 bytes)" unless
            value.is_a?(String) && value.present? && value.bytesize <= 1000
        end
        count = config.fetch("max_pages", 20)
        raise Invalid, "max_pages must be an integer from 1 to #{MAX_PAGES}" unless
          count.is_a?(Integer) && count.between?(1, MAX_PAGES)
        pagination = NumberedPageURL.build(start_url: page.url, parameter: config["page_parameter"])
        raise Invalid, "ResourceList ##{page.id} must start at page 0 or 1" unless pagination.first_page.in?([0, 1])
        document = Nokogiri::HTML("")
        %w[next_xpath terminal_xpath].each do |key|
          raise Invalid, "#{key} must select DOM nodes" unless document.xpath(config.fetch(key)).is_a?(Nokogiri::XML::NodeSet)
        end
        [page.id.to_s, config.merge("max_pages" => count, "page_parameter" => pagination.parameter)]
      end
      raise Invalid, "Combined page budget exceeds #{MAX_TOTAL_PAGES}" if
        @lists.values.sum { |config| config.fetch("max_pages") } > MAX_TOTAL_PAGES
      @lists.each_value { |config| config.each_value(&:freeze); config.freeze }
      @lists.freeze
      # Validate the entire retained configuration, but collect only the active
      # language(s). Deactivated counterparts are never deleted or reassigned.
      @pages.select! { |page| website.active_resource_list_language?(page.language) }
      raise Invalid, "No ResourceList for the selected language mode" if @pages.empty?
      if language_mode == "bilingual" && @pages.map(&:language).uniq.sort != %w[en fr]
        raise Invalid, "Bilingual mode requires EN and FR ResourceLists"
      end
    rescue ArgumentError, Nokogiri::XML::XPath::SyntaxError => error
      raise if error.is_a?(Invalid)
      raise Invalid, error.message
    end
  end
end
