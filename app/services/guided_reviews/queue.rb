module GuidedReviews
  # Reads saved Statements only; never instantiates VisualCapture or runs DSL.
  class Queue
    MODES = %w[future new changed unreviewed current selected].freeze
    DEFAULT_MODE = 'future'.freeze
    REVIEW_MODES = %w[quick full extended].freeze
    BASE_REVIEW_SECONDS = 3
    def initialize(website, mode: DEFAULT_MODE, ids: [], offset: 0, review: 'quick')
      raise ArgumentError, 'Unknown queue' unless MODES.include?(mode)
      raise ArgumentError, 'Unknown review scope' unless REVIEW_MODES.include?(review)
      @review = review
      @site, @mode, @ids, @offset = website, mode, ids, Integer(offset).clamp(0, 10_000)
    end

    def call
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
        if @mode == 'selected'
          raise ArgumentError, 'Select1–10 Website Event IDs' unless @ids.size.between?(1,10)
          selected = @site.webpages.event_pages.where(id: @ids).to_a
          raise ArgumentError, 'Event outside Website' unless selected.size == @ids.uniq.size
          # Resolve explicit identities individually so the Website Health
          # assessment limit cannot silently omit selected Events.
          groups = selected.reduce({}) { |all, page| all.merge(Health::Evidence.new(website: @site, webpage: page).groups) }
        else
          evidence = Health::Evidence.new(website: @site)
          groups = case @mode
                   when 'future' then evidence.future_resolved
                   when 'current' then evidence.current_resolved
                   else evidence.groups.except(*evidence.historical.keys)
                   end
        end
        result = groups.values.sort_by { |pages| pages.map(&:id).min }.filter_map { |pages| event(pages) }
        result.drop(@offset).first(10)
      end
    end

    private

    def event(pages)
      page = pages.find { |p| p.language == @site.default_language && !p.resource_list_identity_pending? }
      return unless page && safe_url?(page.url)
      rows = Statements::EffectiveSelection.apply(Statement.where(webpage_id: pages.map(&:id), selected_individual: true,
        source_id: @site.sources.select(:id))).includes(:webpage, source: :property).to_a
      rows.select! { |row| (row.source.language.presence || @site.default_language) == row.webpage.language }
      reviews = EventReviewAssessment.where(website: @site, statement_id: rows.map(&:id)).order(:id).to_a.group_by(&:statement_id).transform_values(&:last)
      changed = rows.any? { |row| reviews[row.id] && reviews[row.id].evidence.dig('statement','cache') != row.cache }
      unreviewed = rows.any? { |row| !same_review?(row, reviews[row.id]) }
      return if @mode == 'changed' && !changed
      return if @mode == 'unreviewed' && !unreviewed
      return if @mode == 'new' && (reviews.any? || rows.none? { |row| row.status == 'initial' })
      primary = EventReviews::PrimaryContent.value_presenter
      required = Events::ResourcePublishability.required_fields_by_page(pages)
      definitions = EventReviews::PrimaryContent::GROUPS.first(@review == 'quick' ? 5 : 10)
      if @review == 'extended'
        covered = definitions.flat_map(&:last)
        applicable = Statements::RefreshWebpageStatementsService.property_ids_for_class_name('Event', [])
        rows.map(&:source).map(&:property).uniq(&:id).sort_by(&:id).each do |property|
          definitions += [["property_#{property.id}", property.label, [property.label]]] if applicable.include?(property.id) && !covered.include?(property.label)
        end
      end
      steps = definitions.flat_map do |key, label, labels|
        fields = rows.select { |row| labels.include?(row.source.property.label) }
        fields = fields.reject { |row| primary.values(row).empty? } if key == 'location' && fields.any? { |row| primary.values(row).any? }
        fields = fields.sort_by { |row| [row.webpage.language == @site.default_language ? 0 : 1, row.id] }
        next [{label: label == 'Photo' ? 'Image' : label, values: [], selectors: [], seconds: review_seconds(key), missing_value: true, required: required.values.any? { |requirements| (requirements.keys & labels).any? }}] if fields.empty?
        fields.map do |row|
          next unless safe_url?(row.webpage.url)
          values = primary.values(row).map { |v| CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(v)) }
          selectors, selector_notes = selectors_for(row)
          details = StepPresentation.new(row, primary: primary, key: key).call
          details[:evidence][:previous_expected_absence] = reviews[row.id]&.verdict == 'expected_absence'
          details[:evidence][:absence] = values.empty? ? (required.fetch(row.webpage_id, {}).key?(row.source.property.label) ? 'required value missing' : 'expected alternative / optional absence') : nil
          {label: key == 'photo' ? 'Image' : label, source: row.source_id, statement_id: row.id, manual: row.manual?, values: values, **details,
            document_url: row.webpage.url, language: row.webpage.language, selectors: selectors.uniq.map { |selector| selector.merge(group: Digest::SHA256.hexdigest([row.webpage.url, row.webpage.language, selector[:kind], selector[:expression]].to_json).first(12)) },
            missing_value: values.empty?, required: required.fetch(row.webpage_id, {}).key?(row.source.property.label),
            seconds: review_seconds(key, values.size),
            notes: selector_notes}
        end.compact
      end
      steps = combine_offers(steps)
      steps = steps.flat_map { |step| step[:label] == 'Image' && step[:values].many? ? step[:values].map { |value| step.merge(values: [value]) } : [step] }
      {id: page.id, identity: page.rdf_uri, url: page.url, site: @site.name, language: page.language, base_seconds: BASE_REVIEW_SECONDS, steps: steps}
    end

    def combine_offers(steps)
      seen = []
      steps.filter_map do |step|
        next step unless step[:label] == 'AggregateOffer'
        key = step.values_at(:document_url, :language)
        next if seen.include?(key)
        seen << key
        fields = steps.select { |item| item[:label] == 'AggregateOffer' && item.values_at(:document_url, :language) == key }
        next step if fields.one?
        step.merge(values: fields.flat_map { |field| field[:values] }, selectors: fields.flat_map { |field| field[:selectors] }.uniq,
          manual: fields.any? { |field| field[:manual] }, missing_value: fields.all? { |field| field[:missing_value] },
          seconds: BASE_REVIEW_SECONDS * fields.size, notes: fields.flat_map { |field| field[:notes] || [] }.uniq,
          presentation: {summary: fields.map { |field| "#{field.dig(:presentation, :field_label) || 'Offer'}: #{field[:values].join(' · ')}" }.join("\n")},
          evidence: {fields: fields.map { |field| field[:evidence] }},
          additional_inputs: fields.flat_map { |field| field[:additional_inputs] || [] }.uniq)
      end
    end

    def selectors_for(row)
      transformed = false; changed_document = false; selectors = []; notes = []
      Dsl::LibraryExpander.call(row.source.algorithm_value.to_s).fetch(:steps).each do |step|
        kind, _, expression = step.partition('=')
        if EventReviews::VisualCapture::DOCUMENT_CONTEXT_STEPS.include?(kind)
          changed_document = true
        elsif %w[ruby json].include?(kind)
          transformed = true
        elsif %w[xpath xpath_sanitize css].include?(kind) && !changed_document
          selectors << {kind: kind, expression: expression, approximate: transformed || selectors.any?}
        end
      end
      notes << 'Later document context is unverified; inspect recorded inputs or Trace.' if changed_document
      [selectors, notes]
    rescue Dsl::LibraryExpander::Error
      [[], ['Source expansion unavailable; retained values remain inspectable. No extraction was attempted.']]
    end

    def review_seconds(key, value_count = 0)
      BASE_REVIEW_SECONDS * (key == 'description' ? 2 : key == 'dates' ? [value_count, 1].max : 1)
    end

    def same_review?(row, review)
      return false unless review && (EventReviewAssessment::POSITIVE + ['expected_absence']).include?(review.verdict)
      evidence = review.evidence
      source = evidence['source'].to_h
      evidence.dig('statement','cache') == row.cache && evidence['identity'] == row.webpage.rdf_uri &&
        evidence['default_language'] == @site.default_language && source['algorithm_digest'] == Digest::SHA256.hexdigest(row.source.algorithm_value.to_s) &&
        source['id'] == row.source_id && source['language'] == row.source.language && source['property_id'] == row.source.property_id &&
        source['expanded_digest'] == Digest::SHA256.hexdigest(JSON.generate(Dsl::LibraryExpander.call(row.source.algorithm_value.to_s).fetch(:steps)))
    rescue Dsl::LibraryExpander::Error
      false
    end

    def safe_url?(value)
      uri = URI.parse(value)
      %w[http https].include?(uri.scheme) && uri.host.present? && uri.userinfo.nil? && uri.port == uri.default_port
    rescue URI::InvalidURIError
      false
    end
  end
end
