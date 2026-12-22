# frozen_string_literal: true

module Health
  # Current selected Source membership, not a prediction of failures. Reuse
  # the caller's saved-evidence Event classification; never extrapolate from
  # the Transition sample or its bounded examples.
  class TransitionExposure
    def self.call(findings:, evidence:)
      new(findings, evidence).call
    end

    def initialize(findings, evidence)
      @findings, @evidence = findings, evidence
    end

    def call
      candidates = @findings.select { |finding| finding[:phase] == "statements" && finding[:source_id] && finding[:property_id] }
      return @findings if candidates.empty?

      website_id = @evidence.website.id
      source_ids = candidates.map { |finding| finding[:source_id] }.uniq
      properties = Source.where(website_id: website_id, id: source_ids).pluck(:id, :property_id).to_h
      members = Statement.joins(:webpage, :source)
        .where(webpage_id: @evidence.pages.map(&:id), source_id: source_ids, selected_individual: true, manual: false)
        .where(webpages: { website_id: website_id }, sources: { website_id: website_id })
        .distinct.pluck(:source_id, :webpage_id).group_by(&:first)
      current = identity_by_page(@evidence.current_resolved)
      unresolved = identity_by_page(@evidence.unresolved.except(*(@evidence.current.keys | @evidence.pending.keys)))
      summaries = {}
      candidates.each do |finding|
        source = finding[:source_id]
        next unless finding[:website_id] == website_id && properties[source] == finding[:property_id]

        finding[:potential_exposure] = summaries[source] ||= describe(members.fetch(source, []).map(&:last), current, unresolved)
      end
      @findings
    end

    private

    def identity_by_page(groups)
      groups.each_with_object({}) do |(key, pages), index|
        pages.each { |page| index[page.id] = key }
      end
    end

    def describe(page_ids, current, unresolved)
      current_pages = page_ids.select { |id| current.key?(id) }
      identities = current_pages.map { |id| current.fetch(id) }.uniq.size
      complete = @evidence.webpage.nil? && @evidence.complete_sample?
      { basis: "current_stored_selected_nonmanual_membership", assessed_webpages: @evidence.pages.size,
        scope_webpages: @evidence.total_pages, complete_scope: complete, selected_webpages: page_ids.size,
        current_event_identities: identities, current_webpages: current_pages.size,
        unresolved_only_event_identities: page_ids.filter_map { |id| unresolved[id] }.uniq.size,
        website_current_event_identities: complete ? identities : nil,
        execution_lineage: "unverified", failure_prediction: "unverified" }
    end
  end
end
