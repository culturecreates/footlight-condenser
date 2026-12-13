# frozen_string_literal: true

module EventReviews
  # Diagnostic projection of saved selectors on one saved document. Does not
  # execute DSL/Ruby, load publisher assets, or infer a translated/shared owner.
  class VisualCapture
    Unavailable = Class.new(StandardError)
    MAX_FIELDS = 100
    MAX_NODES = 15_000
    MAX_MATCHES = 120
    DOCUMENT_CONTEXT_STEPS = %w[url urls renderjs_url post_url json_url api accumulate url_xpath uri %%RL-URL%% get_sorted_calendars].freeze
    attr_reader :page, :pages, :fields, :html, :original_html, :document, :metadata, :presentation_adjustments, :additional_input, :primary_fingerprint

    def initialize(page, statement_id: nil, dependency: nil)
      @page = page
      @site = page.website
      @pages = @site.webpages.event_pages.where(rdf_uri: Webpages::PublisherUrl.identity_variants(page.rdf_uri)).order(:id).to_a
      raise Unavailable, 'An established Event identity is required' if page.resource_list_identity_pending?
      @document = Distillator::CachedDocumentResolver.call(website: @site, url: page.url, wringer: nil, local_only: true)
      raise Unavailable, 'No bounded local capture; no fetch was attempted' unless document && document.content.is_a?(String) &&
        document.content.present? && document.content.bytesize <= Evidence::MAX_BYTES
      @primary_fingerprint = document.fingerprint
      scope = Statement.where(webpage_id: pages.map(&:id), selected_individual: true, source_id: @site.sources.select(:id))
      rows = Statements::EffectiveSelection.apply(scope).includes(:webpage, source: :property).sort_by do |row|
        [row.source.property_id, row.source.language.blank? || row.source.language == @site.default_language ? 0 : 1, row.source.language.to_s, row.id]
      end
      raise Unavailable, 'Too many selected fields for this bounded visual comparison; use Property focus' if rows.size > MAX_FIELDS
      if statement_id || dependency
        row = rows.find { |item| item.id == statement_id }
        raise Unavailable, 'Additional input is outside the effective Event fields' unless row && dependency.is_a?(Integer) && dependency >= 0
        language = row.source.language.presence || @site.default_language
        raise Unavailable, 'Inspect the authoritative language representation for this field' unless page.language == language && row.webpage.language == language
        @additional_input = DocumentChain.new(row).entries.find { |entry| entry[:index] == dependency }
        raise Unavailable, 'INCONCLUSIVE: no authenticated local additional input; no fetch was attempted' unless additional_input && additional_input[:document]
        @document = additional_input[:document]
        rows = [row]
      end
      parsed = Nokogiri::HTML.parse(document.content, nil, nil, Nokogiri::XML::ParseOptions::NONET | Nokogiri::XML::ParseOptions::RECOVER)
      raise Unavailable, 'Document is too large for bounded visual matching; use text inspection' if parsed.xpath('//*').size > MAX_NODES
      mappings = Hash.new { |hash, key| hash[key] = [] }
      metadata = []
      @fields = rows.map { |row| map_field(row, parsed, mappings, metadata) }
      @presentation_adjustments = []
      sanitize!(parsed)
      mappings.each do |node, inputs|
        next unless node.parent
        colors = inputs.map { |input| input[:color] }.uniq
        node['title'] = inputs.map { |input| input[:label] }.uniq.join(' | ')
        node['data-review-match'] = inputs.map { |input| input[:statement_id] }.uniq.join(' ')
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
      # An iframe with no overflow (or one at its boundary) must not pass a
      # wheel gesture to the outer assessment form and move principal values.
      # This changes interaction only, in both inert layout projections.
      parsed.css('html,body').each { |node| node['style'] = "#{node['style']};overscroll-behavior:contain!important" }
      @metadata = metadata.group_by { |item| item[:statement_id] }
      @original_html = parsed.to_html
      compact = CompactPreview.new(original_html)
      @html = compact.html
      @presentation_adjustments = compact.adjustments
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
      field = colors.merge(statement: row, match_count: 0, outlined: 0, metadata: 0, warnings: [], inputs: [], correspondences: [], diagnostics: [], recognitions: [], retained_values: [], document_chain: DocumentChain.new(row).snapshot)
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
      field[:retained_values] = VisualCorrespondence.new(row, parsed, page_url: page.url).retained
      changes_context = steps.any? { |step| DOCUMENT_CONTEXT_STEPS.include?(step.partition('=').first) }
      if changes_context && !additional_input
        field[:warnings] << 'Source changes document context; a direct overlay is not established. Use Trace.'
        return field
      end
      transformed = false
      selectors = 0
      candidates = []
      steps.first(40).each do |step|
        type, _, expression = step.partition('=')
        if %w[ruby json].include?(type)
          transformed = true
          next
        end
        next unless %w[xpath xpath_sanitize css].include?(type)
        if transformed && !additional_input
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
          value = (node.is_a?(Nokogiri::XML::Attr) ? node.value : node.text).to_s
          candidates << { node: node, element: element, value: value, hidden: VisualCorrespondence.hidden?(element), attribute: node.is_a?(Nokogiri::XML::Attr) }
        end
      end
      result = VisualCorrespondence.new(row, parsed, page_url: additional_input ? additional_input[:url] : page.url).call(candidates, additional_input ? [] : steps)
      field[:diagnostics] = result[:diagnostics]
      field[:recognitions] = result[:recognitions]
      field[:retained_values] = result[:retained]
      if additional_input
        field[:warnings] << 'Recorded additional input: saved-value correspondence only. Selector stage and Ruby transformations are not established; these are corroborating highlights, not direct extraction proof.'
        result[:matches].each { |item| item.merge!(kind: 'corroborating_dependency', confidence: 'saved_value_match_step_context_unverified') }
      end
      result[:matches].each do |item|
        element = item[:element]
        hidden = VisualCorrespondence.hidden?(element)
        label = "#{row.source.property.label} · #{language.presence || 'Shared'} · Source ##{row.source_id} · #{item[:kind].humanize} · #{item[:confidence].humanize}"
        field[:correspondences] << { path: item[:node].path, kind: item[:kind], confidence: item[:confidence], retained_indices: item[:retained_indices], visible: !hidden }
        if hidden || item[:node].is_a?(Nokogiri::XML::Attr)
          metadata << colors.merge(statement_id: row.id, label: label, value: (item[:raw_value] || item[:value]).truncate(500), kind: item[:kind], confidence: item[:confidence])
          field[:metadata] += 1
        end
        unless hidden
          mappings[element] << { color: colors[:color], label: label, statement_id: row.id }
          field[:outlined] += 1
          field[:inputs] << element.text.to_s.squish.truncate(500) if field[:inputs].size < 5
        end
      end
      # Non-corresponding metadata remains inspectable inside the collapsed strip,
      # without promoting it to a retained-value highlight.
      candidates.select { |item| item[:hidden] || item[:attribute] }.each do |item|
        next if result[:matches].any? { |matched| matched[:node] == item[:node] }
        metadata << { color: '#777', background: '#eee', statement_id: row.id,
          label: "#{row.source.property.label} · Source ##{row.source_id} · Unfiltered metadata candidate", value: item[:value].truncate(500),
          kind: 'unfiltered_candidate', confidence: 'not_established' }
      end
      field[:warnings] << 'No direct DOM selector (fixed/manual, structured-data or conditional Source).' if selectors.zero?
      field[:warnings] << 'No matching node in this saved capture.' if selectors.positive? && field[:match_count].zero?
      field[:warnings] << 'Final value includes transformations; matched inputs and corroborating content are not proof of arbitrary Ruby execution or semantic correctness.' if transformed
      field[:warnings] << 'Manual override: the outlined extraction input may differ from the saved manual value.' if row.manual?
      field
    rescue Dsl::LibraryExpander::Error, Nokogiri::XML::XPath::SyntaxError, Nokogiri::CSS::SyntaxError
      field[:warnings] << 'Source selector could not be mapped safely; no fallback selector was invented.'
      field
    end

    def sanitize!(parsed)
      unavailable_media = parsed.css('iframe,frame,object,embed,video,audio').flat_map do |node|
        [node, *node.ancestors.first(3)].select { |parent| %w[div section figure video audio].include?(parent.name) }
      end
      parsed.css('script,iframe,frame,object,embed,base,link,meta').remove
      parsed.traverse do |node|
        next unless node.element?
        node.attribute_nodes.each do |attribute|
          node.remove_attribute(attribute.name) if attribute.name.downcase.start_with?('on', 'data-review-') || %w[href xlink:href action formaction srcdoc srcset ping target download background].include?(attribute.name.downcase)
        end
        if node['src'] && !(node.name == 'img' && node['src'].match?(%r{\Adata:image/(?:png|jpeg|gif|webp);base64,}i))
          node.remove_attribute('src')
          node['alt'] ||= 'Remote image disabled in saved capture'
        end
        node['data-review-unavailable-image'] = 'true' if node.name == 'img' && node['src'].blank?
        node['disabled'] = 'disabled' if %w[input button select textarea].include?(node.name)
        node['contenteditable'] = 'false' if node['contenteditable']
      end
      # Set only after removing publisher-provided data-review-* attributes.
      # The compact projection still checks for meaningful/matched content.
      unavailable_media.each { |node| node['data-review-unavailable-media'] = 'true' if node.parent }
    end
  end
end
