module GuidedReviews
  # Shares saved-value presentation and authenticated input receipts with the
  # previous workspace; never builds a publisher projection or runs extraction.
  class StepPresentation
    def initialize(row, primary:, key:)
      @row, @primary, @key = row, primary, key
    end

    def call
      presentation = {}
      if @key == 'dates'
        presentation[:summary] = @primary.dates(@row, grouped: true)
        presentation[:schedules] = @primary.schedules(@row)
      elsif %w[location performer].include?(@key)
        presentation[:entities] = @primary.entities(@row)
      elsif @key == 'offer'
        presentation[:offer_type] = @primary.offer_type({fields: [{statement: @row}]})
        presentation[:field_label] = {'AggregateOffer URL'=>'Tickets', 'Price description'=>'Price qualifier', 'AggregateOffer note'=>'Offer note', 'AggregateOffer type'=>'Offer type'}.fetch(@row.source.property.label, @row.source.property.label)
      end
      entity_context = %w[location performer].include?(@key) ? EventReviews::Evidence.new(@row).linked_entities : []
      chain = EventReviews::DocumentChain.new(@row).snapshot.deep_stringify_keys
      documents = chain.fetch('documents').map do |entry|
        # Receipt data stays evidence, never browser execution instructions.
        entry.slice('index', 'state', 'url', 'reason', 'fingerprint', 'provenance', 'http_status', 'observed_at', 'last_attempt_at')
      end
      { presentation: presentation, evidence: { statement_id: @row.id, source_id: @row.source_id,
          historical_status: @row.status, last_extraction: @row.fetch_provenance.to_h, linked_entities: entity_context, manual: @row.manual?, raw_value: @row.cache,
          document_warnings: chain['warnings'] }, additional_inputs: documents }
    end
  end
end
