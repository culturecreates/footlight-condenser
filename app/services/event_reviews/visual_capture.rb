# frozen_string_literal: true

module EventReviews
  # Diagnostic projection of saved selectors on one saved document. Does not
  # execute DSL/Ruby, load publisher assets, or infer a translated/shared owner.
  class VisualCapture
    Unavailable = Class.new(StandardError)
    MAX_FIELDS = 100
    MAX_NODES = 15_000
    MAX_MATCHES = 120
    attr_reader :page, :pages, :fields, :html, :document

    def initialize(page)
      @page = page
      @site = page.website
      @pages = @site.webpages.event_pages.where(rdf_uri: Webpages::PublisherUrl.identity_variants(page.rdf_uri)).order(:id).to_a
      raise Unavailable, 'An established Event identity is required' if page.resource_list_identity_pending?
      @document = Distillator::CachedDocumentResolver.call(website: @site, url: page.url, wringer: nil, local_only: true)
      raise Unavailable, 'No bounded local capture; no fetch was attempted' unless document && document.content.is_a?(String) &&
        document.content.present? && document.content.bytesize <= Evidence::MAX_BYTES
      parsed = Nokogiri::HTML.parse(document.content, nil, nil, Nokogiri::XML::ParseOptions::NONET | Nokogiri::XML::ParseOptions::RECOVER)
      raise Unavailable, 'Document is too large for bounded visual matching; use text inspection' if parsed.xpath('//*').size > MAX_NODES
      scope = Statement.where(webpage_id: pages.map(&:id), selected_individual: true, source_id: @site.sources.select(:id))
      rows = Statements::EffectiveSelection.apply(scope).includes(:webpage, source: :property).sort_by do |row|
        [row.source.property_id, row.source.language.blank? || row.source.language == @site.default_language ? 0 : 1, row.source.language.to_s, row.id]
      end
      raise Unavailable, 'Too many selected fields for this bounded visual comparison; use Property focus' if rows.size > MAX_FIELDS
      mappings = Hash.new { |hash, key| hash[key] = [] }
      metadata = []
      @fields = rows.map { |row| map_field(row, parsed, mappings, metadata) }
      sanitize!(parsed)
      mappings.each do |node, inputs|
        next unless node.parent
        colors = inputs.map { |input| input[:color] }.uniq
        node['title'] = inputs.map { |input| input[:label] }.uniq.join(' | ')
        rings = colors.each_with_index.map { |color, index| "0 0 0 #{3 + index * 3}px #{color}" }.join(',')
        node['style'] = "#{node['style']};outline:3px solid #{colors.first}!important;outline-offset:2px!important;box-shadow:#{rings}!important"
      end
      head = parsed.at_css('head')
      unless head
        head = Nokogiri::XML::Node.new('head', parsed)
        parsed.root.prepend_child(head)
      end
      policy = Nokogiri::XML::Node.new('meta', parsed)
      policy['http-equiv'] = 'Content-Security-Policy'
      policy['content'] = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'"
      head.prepend_child(policy)
      body = parsed.at_css('body') || parsed.root
      if metadata.any?
        strip = Nokogiri::XML::Node.new('section', parsed)
        strip['style'] = 'display:block!important;padding:12px!important;background:white!important;color:black!important;border:2px solid #555!important'
        heading = Nokogiri::XML::Node.new('strong', parsed)
        heading.content = 'Publisher metadata / non-visible matches (not visible page content)'
        strip.add_child(heading)
        metadata.group_by { |item| item[:statement_id] }.each_value do |matches|
          item = matches.first
          chip = Nokogiri::XML::Node.new('details', parsed)
          chip['style'] = "display:block!important;padding:6px!important;margin:8px 0!important;color:black!important;background:#{item[:background]}!important;border:3px solid #{item[:color]}!important"
          summary = Nokogiri::XML::Node.new('summary', parsed)
          summary['style'] = 'display:list-item!important;color:black!important;cursor:pointer!important'
          summary.content = "#{item[:label]} — #{matches.size} metadata / hidden matches"
          chip.add_child(summary)
          matches.each do |match|
            text = Nokogiri::XML::Node.new('pre', parsed)
            text['style'] = 'white-space:pre-wrap!important;overflow-wrap:anywhere!important;color:black!important'
            text.content = match[:value]
            chip.add_child(text)
          end
          strip.add_child(chip)
        end
        body.prepend_child(strip)
      end
      @html = parsed.to_html
    rescue Distillator::CachedDocumentResolver::Unavailable, Nokogiri::XML::SyntaxError => error
      raise Unavailable, "Visual capture unavailable (#{error.class.name}); use text inspection"
    end

    def self.colors(property_id)
      hue = (property_id * 137.508) % 360
      { color: "hsl(#{hue.round(2)},100%,38%)", background: "hsl(#{hue.round(2)},90%,88%)" }
    end

    private

    def map_field(row, parsed, mappings, metadata)
      colors = self.class.colors(row.source.property_id)
      field = colors.merge(statement: row, match_count: 0, outlined: 0, metadata: 0, warnings: [], inputs: [])
      language = row.source.language.to_s.downcase
      target = language.presence || @site.default_language.to_s.downcase
      unless page.language.to_s.downcase == target
        field[:warnings] << (language.blank? ? 'Shared field: only the default-language page is its capture source.' : "Language-specific field: inspect the #{language.upcase} capture if needed.")
        return field
      end
      if row.webpage.language.to_s.downcase != target
        field[:warnings] << 'Selected value belongs to a different language representation; this capture is not its established extraction input.'
        return field
      end
      steps = Dsl::LibraryExpander.call(row.source.algorithm_value.to_s).fetch(:steps)
      if steps.any? { |step| %w[url urls url_xpath uri %%RL-URL%%].include?(step.partition('=').first) }
        field[:warnings] << 'Source changes document context; a direct overlay is not established. Use Trace.'
        return field
      end
      transformed = false
      selectors = 0
      steps.first(40).each do |step|
        type, _, expression = step.partition('=')
        if %w[ruby json].include?(type)
          transformed = true
          next
        end
        next unless %w[xpath xpath_sanitize css].include?(type)
        if transformed
          field[:warnings] << 'A selector after a transformation is not projected without its actual execution context.'
          next
        end
        selectors += 1
        nodes = type == 'css' ? parsed.css(expression) : parsed.xpath(expression)
        unless nodes.is_a?(Nokogiri::XML::NodeSet)
          field[:warnings] << 'Scalar selector result has no page element to outline.'
          next
        end
        field[:match_count] += nodes.size
        field[:warnings] << 'Match display limited to 120 nodes.' if nodes.size > MAX_MATCHES
        nodes.first(MAX_MATCHES).each do |node|
          element = node.element? ? node : node.parent
          next unless element&.element?
          hidden = element.ancestors.to_a.push(element).any? { |parent| %w[head script style meta link title].include?(parent.name) || parent['hidden'] ||
            (parent.name == 'input' && parent['type'].to_s.downcase == 'hidden') || parent['style'].to_s.match?(/display\s*:\s*none/i) }
          if hidden || node.is_a?(Nokogiri::XML::Attr)
            metadata << colors.merge(statement_id: row.id, label: "#{row.source.property.label} · #{language.presence || 'Shared'} · Source ##{row.source_id}", value: (node.is_a?(Nokogiri::XML::Attr) ? node.value : node.text).to_s.truncate(500))
            field[:metadata] += 1
          end
          unless hidden
            mappings[element] << { color: colors[:color], label: "#{row.source.property.label} · #{language.presence || 'Shared'} · Source ##{row.source_id}" }
            field[:outlined] += 1
            field[:inputs] << element.text.to_s.squish.truncate(500) if field[:inputs].size < 5
          end
        end
      end
      field[:warnings] << 'No direct DOM selector (fixed/manual, structured-data or conditional Source).' if selectors.zero?
      field[:warnings] << 'No matching node in this saved capture.' if selectors.positive? && field[:match_count].zero?
      field[:warnings] << 'Final value includes transformations; borders identify selector input, not proof of the final value.' if transformed
      field[:warnings] << 'Manual override: the outlined extraction input may differ from the saved manual value.' if row.manual?
      field
    rescue Dsl::LibraryExpander::Error, Nokogiri::XML::XPath::SyntaxError, Nokogiri::CSS::SyntaxError
      field[:warnings] << 'Source selector could not be mapped safely; no fallback selector was invented.'
      field
    end

    def sanitize!(parsed)
      parsed.css('script,iframe,frame,object,embed,base,link,meta').remove
      parsed.traverse do |node|
        next unless node.element?
        node.attribute_nodes.each do |attribute|
          node.remove_attribute(attribute.name) if attribute.name.downcase.start_with?('on') || %w[href xlink:href action formaction srcdoc srcset ping target download background].include?(attribute.name.downcase)
        end
        if node['src'] && !(node.name == 'img' && node['src'].match?(%r{\Adata:image/(?:png|jpeg|gif|webp);base64,}i))
          node.remove_attribute('src')
          node['alt'] ||= 'Remote image disabled in saved capture'
        end
        node['disabled'] = 'disabled' if %w[input button select textarea].include?(node.name)
        node['contenteditable'] = 'false' if node['contenteditable']
      end
    end
  end
end
