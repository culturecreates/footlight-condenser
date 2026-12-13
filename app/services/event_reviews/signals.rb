# frozen_string_literal: true

module EventReviews
  # Review projections of canonical Health/publication evidence, never a new
  # applicability, lifecycle or publication policy. Raw failures remain visible
  # even when effective/manual selection supplies a usable retained value.
  class Signals
    attr_reader :requirements

    def initialize(evidence)
      @evidence = evidence
      @current_page_ids = evidence.current_resolved.values.flatten.map(&:id).to_set
      @requirements = Events::ResourcePublishability.required_fields_by_page(evidence.pages)
      rows = Health::StatementCurrency.rows(evidence.pages.map(&:id))
      @problems = Health::StatementFindings.new(rows, evidence).affected_rows('problem_status')
      @attempts = Health::AcquisitionObservation.new(evidence).failed_attempt_rows(evidence.pages.map(&:id))
    end

    def required?(row)
      label = row.source.property.label
      fields = requirements.fetch(row.webpage_id, {})
      fields.key?(label) || (label == 'VirtualLocation' && fields['Location'] == [])
    end

    def expected_alternative_absence?(row)
      Events::ResourcePublishability::LOCATION_LABELS.include?(row.source.property.label) && !required?(row)
    end

    def operational(pages, property: nil)
      ids = pages.map(&:id)
      labels = property ? [property.label] : nil
      issues = @evidence.issues_for(pages).filter_map do |issue|
        allowed = Events::ResourcePublishability::REQUIREMENTS.fetch(issue[:field])
        next if labels && (labels & allowed).empty?
        { kind: 'publication_requirement', field: issue[:field], reasons: issue[:reasons],
          current: pages.any? { |page| @current_page_ids.include?(page.id) } }
      end
      attempts = @attempts.select { |row| ids.include?(row[:webpage_id]) && (!property || source_ids(property).include?(row[:source_id])) }
      issues += attempts.map { |row| { kind: 'failed_attempt', statement_id: row[:statement_id], source_id: row[:source_id], status: row[:status] } }
      failed_ids = attempts.map { |row| row[:statement_id] }
      issues + @problems.filter_map do |row|
        next unless ids.include?(row[0]) && !failed_ids.include?(row[8]) && (!property || source_ids(property).include?(row[5]))
        { kind: 'problem_status', statement_id: row[8], source_id: row[5] }
      end
    end

    def capture_available?(page)
      @captures ||= {}
      return @captures[page.id] if @captures.key?(page.id)
      doc = Distillator::CachedDocumentResolver.call(website: @evidence.website, url: page.url, wringer: nil, local_only: true)
      @captures[page.id] = !!(doc && doc.content.is_a?(String) && doc.content.present? && doc.content.bytesize <= Evidence::MAX_BYTES)
    rescue Distillator::CachedDocumentResolver::Unavailable
      @captures[page.id] = false
    end

    private

    def source_ids(property)
      @sources ||= {}
      @sources[property.id] ||= @evidence.website.sources.where(property_id: property.id).pluck(:id)
    end
  end
end
