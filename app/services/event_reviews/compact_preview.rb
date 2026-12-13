# frozen_string_literal: true

module EventReviews
  # Reversible layout projection of already sanitized HTML. Never changes the
  # saved document, selector matches, relative content order or capture status.
  class CompactPreview
    CHROME = 'nav,[role="navigation"],header,footer,.site-header,.site-footer,.main-menu,.footer-menu'.freeze
    MEDIA = '[data-review-unavailable-media],video,audio,canvas,[class*="video"],.embed-responsive,.embed-container,.iframe-container,.wp-block-embed,.media-placeholder'.freeze
    attr_reader :html, :adjustments

    def initialize(original)
      parsed = Nokogiri::HTML.parse(original, nil, nil, Nokogiri::XML::ParseOptions::NONET | Nokogiri::XML::ParseOptions::RECOVER)
      @adjustments = []
      parsed.css('img[data-review-unavailable-image]').each do |node|
        # Keep the same node, alt text and simultaneous outline, including when
        # it is matched. Only its unavailable image box is bounded. Do not
        # enlarge tiny/tracking images by replacing their width/height.
        node['style'] = "#{node['style']};max-height:96px!important;min-height:0!important;max-width:100%!important;min-width:0!important"
        @adjustments << 'Unavailable image bounds compacted; original layout and evidence retained.'
      end
      parsed.css('span,div,figure,picture').each do |node|
        images = node.css('img')
        next if images.empty? || images.any? { |image| !image['data-review-unavailable-image'] }
        next if node['data-review-match'] || node.css('[data-review-match]').any? { |match| match.name != 'img' }
        next if text(node).present? || node.at_css('svg,table,input,video,audio')
        next unless node['style'].to_s.match?(/padding-(?:top|bottom)\s*:\s*[\d.]+%|aspect-ratio\s*:/i)
        # Reflow empty responsive reserves without hiding matched image inputs.
        node['style'] = "#{node['style']};padding:0!important;height:auto!important;min-height:0!important;aspect-ratio:auto!important;overflow:visible!important"
        images.each { |image| image['style'] = "#{image['style']};position:relative!important;inset:auto!important;height:auto!important" }
        @adjustments << 'Empty responsive image reserve compacted; original layout and image correspondences retained.'
      end
      parsed.css('.loader,.preloader,.loading-veil,.loading-overlay,#loader,#preloader').each do |node|
        next if protected?(node)
        next unless text(node).blank? || text(node).match?(/\A(?:loading|chargement|please wait|veuillez patienter)[\s.!…]*\z/i)
        # Retain the pre-existing compact loading-veil behavior. The complete
        # inert original projection remains available through the mode switch.
        node.remove
        @adjustments << 'Saved loading cover hidden in compact preview; retained in original layout.'
      end
      parsed.css(CHROME).each do |node|
        next if protected?(node) || compact_ancestor?(node)
        # Do not conceal uncaptured Event content merely because its Source
        # failed or a publisher used a header landmark for the Event itself.
        next if node.at_css('h1,time,[itemprop="startDate"],[itemprop="description"],[itemprop="location"]')
        next if %w[header footer].include?(node.name) && node.ancestors.any? { |parent| %w[article main].include?(parent.name) }
        next if node.name == 'header' && !node.at_css('nav,[role="navigation"]') && node['role'] != 'banner'
        collapse(node, 'Publisher navigation / page chrome', navigation: true)
      end
      parsed.css(MEDIA).each do |node|
        next if protected?(node) || compact_ancestor?(node)
        # An unavailable player may still contain meaningful fallback content.
        # Short caption/consent notices remain visible in the native summary;
        # longer publisher content remains expanded. Never drop that text.
        fallback = text(node)
        notice = fallback.present? && fallback.size <= 300 && node.at_css('button[disabled],video,audio,[data-review-unavailable-media]')
        next unless notice || fallback.blank? || fallback.match?(/\A(?:play|play video|watch video|lire la vidéo|vidéo|lecture)[\s.!…]*\z/i)
        next unless node.css('img[src],table,input,svg text').empty?
        collapse(node, 'Unavailable media', caption: (fallback if notice))
      end
      parsed.css('div,section,figure').reverse_each do |node|
        next if protected?(node) || compact_ancestor?(node) || text(node).present?
        next unless node.css('img[src],svg,table,input,details').empty?
        sized = node['style'].to_s.match?(/(?:min-)?height\s*:\s*(?:[2-9]\d{2}|\d{4,})(?:px)|padding(?:-top|-bottom)?\s*:\s*(?:[2-9]\d{2}|\d{4,})px|aspect-ratio\s*:/i)
        next unless sized || node['class'].to_s.split.any? { |name| %w[spacer empty-media media-spacer].include?(name) }
        collapse(node, 'Empty layout space')
      end
      # This stylesheet is part of the trusted projection, not publisher CSS.
      style = Nokogiri::XML::Node.new('style', parsed)
      style.content = '[data-review-collapsed]{display:block!important;position:static!important;float:none!important;clear:both!important;width:auto!important;height:auto!important;min-height:0!important;max-height:none!important;padding:2px 6px!important;margin:4px 0!important;transform:none!important;overflow:visible!important;background:#f7f7f7!important;color:#333!important;font:14px/1.4 sans-serif!important;border:1px dashed #999!important} [data-review-collapsed]>summary{position:static!important;display:list-item!important;cursor:pointer!important;color:#333!important;font:14px/1.4 sans-serif!important} [data-review-collapsed][open]>.review-original-section{display:block!important} [data-review-navigation]{display:none!important}'
      parsed.at_css('head').add_child(style)
      @html = parsed.to_html
    end

    private

    def text(node)
      node.xpath('.//text()[not(ancestor::style) and not(ancestor::script)]').map(&:text).join(' ').squish
    end

    def protected?(node)
      node['data-review-match'].present? || node.at_css('[data-review-match]').present? || node.ancestors.any? { |parent| parent['data-review-match'].present? }
    end

    def compact_ancestor?(node)
      node.ancestors.any? { |parent| parent['data-review-collapsed'] }
    end

    def collapse(node, label, caption: nil, navigation: false)
      details = Nokogiri::XML::Node.new('details', node.document)
      details['data-review-collapsed'] = label
      details['data-review-navigation'] = 'true' if navigation
      summary = Nokogiri::XML::Node.new('summary', node.document)
      summary.content = "#{label}#{" · #{caption}" if caption} · expand original section"
      details.add_child(summary)
      node.replace(details)
      node['class'] = "#{node['class']} review-original-section"
      details.add_child(node)
      @adjustments << "#{label} collapsed in compact preview; original layout and evidence retained."
    end
  end
end
