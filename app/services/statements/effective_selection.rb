# frozen_string_literal: true

module Statements
  # A shared Source can leave selected history on both language pages. Resolve
  # equivalent values by current default ownership, with last-good fallback.
  # Manual choices and genuinely different selected Sources stay authoritative.
  class EffectiveSelection
    Conflict = Class.new(StandardError)

    def self.apply(scope, strict: false, &on_conflict)
      scope = scope.where.not(webpage_id: Webpage.where.not(virtual_replaced_by_id: nil).or(Webpage.where(virtual_canonical_identity_pending: true)).select(:id))
      rows = scope.includes(source: :property, webpage: :website).to_a
      kept = rows.group_by { |row| [row.webpage.website_id, row.webpage.rdf_uri, row.source_id] }.flat_map do |_, group|
        next group unless group.size > 1 && group.first.source.language.blank? &&
          ResourceLists::BilingualPropertyAudit::COMPOSITE.include?(group.first.source.property.label) && group.map { |row| row.webpage.language }.uniq.size > 1
        manual = group.select(&:manual?)
        candidates = manual.any? ? manual : group.select { |row| row.status.in?(%w[ok updated]) }
        candidates = group if candidates.empty?
        if manual.size > 1 || !equivalent?(candidates)
          if strict
            error = Conflict.new("Conflicting selected language-neutral Source #{group.first.source_id}")
            raise error unless on_conflict
            on_conflict.call(group.first.webpage.rdf_uri, error)
            next []
          end
          next group
        end
        preferred = candidates.select { |row| row.webpage.language == row.webpage.website.default_language }
        preferred.one? ? preferred : candidates.one? ? candidates : [candidates.min_by(&:id)]
      end
      scope.where(id: kept.map(&:id))
    end

    def self.equivalent?(rows)
      return true if rows.one? || rows.map(&:cache).uniq.one?
      property = rows.first.source.property.label
      return false unless ResourceLists::BilingualPropertyAudit::SUPPORTED.include?(property)
      values = rows.map { |row| ResourceLists::BilingualPropertyAudit.normalize_value(property, row.cache) }
      values.none?(&:nil?) && values.uniq.one?
    end
    private_class_method :equivalent?
  end
end
