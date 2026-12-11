# frozen_string_literal: true

module Health
  # Saved evidence, not a reconciliation result or a determination that a Place
  # does not exist. A shared name is a review group, never an identity decision.
  class EntityBacklog
    PROPERTIES = ["Location", "Performed by", "Organized by"].freeze
    CLASSES = %w[Place Person Organization].freeze
    MANUAL_MARKERS = ["Manually added", "Manually deleted"].freeze

    def self.call(website:, limit: Evidence::MAX_PAGES, as_of: Time.current)
      new(Evidence.new(website: website, limit: limit, as_of: as_of)).call
    end

    def initialize(evidence)
      @evidence = evidence
    end

    def call
      identity_by_page = {}
      @evidence.current_resolved.each do |identity, pages|
        pages.each { |page| identity_by_page[page.id] = identity }
      end
      scope = Statement.joins(source: :property).where(webpage_id: identity_by_page.keys, selected_individual: true,
        sources: { website_id: @evidence.website.id },
        properties: { label: PROPERTIES, rdfs_class_id: RdfsClass.where(name: "Event").select(:id) })
      scope = Statements::EffectiveSelection.apply(scope)
      findings = []
      unclassified = 0
      examined = 0
      scope.includes(:webpage, source: :property).find_each do |statement|
        examined += 1
        entries = parse(statement.cache)
        if entries.nil?
          unclassified += 1
          next
        end
        extracted = entries.reject { |entry| MANUAL_MARKERS.include?(entry[0]) }
        deleted = entries.select { |entry| entry[0] == "Manually deleted" }.flat_map { |entry| uris(entry) }.uniq
        manual = entries.select { |entry| entry[0] == "Manually added" }.flat_map { |entry| uris(entry) }.uniq - deleted
        extracted.each do |entry|
          name, klass = entry
          links = uris(entry) - deleted
          # An existing effective manual choice can cover the sole extracted
          # item. With several items it is not attributed to any one name.
          next if extracted.one? && links.empty? && manual.one?
          effective = (links + manual).uniq
          kind = if links.empty?
                   manual.any? ? "manual_review" : "unlinked"
                 elsif klass == "Place" && effective.many?
                   "multiple_links"
                 end
          next unless kind
          findings << { name: name, entity_class: klass, property: statement.source.property.label, kind: kind,
            statement_id: statement.id, webpage_id: statement.webpage_id, source_id: statement.source_id,
            identity: identity_by_page.fetch(statement.webpage_id), status: statement.status,
            manual: statement.manual?, links: effective, url: statement.webpage.url }
        end
      end
      groups = findings.group_by { |row| row.values_at(:property, :entity_class, :name, :kind) }.map do |(property, klass, name, kind), members|
        members = members.uniq { |row| row[:statement_id] }.sort_by { |row| [row[:identity], row[:statement_id]] }
        { property: property, entity_class: klass, name: name, kind: kind, members: members,
          events: members.map { |row| row[:identity] }.uniq.size,
          statements: members.size, protected_statements: members.count { |row| row[:manual] } }
      end.sort_by { |group| [-group[:events], -group[:statements], group[:entity_class], group[:name], group[:kind]] }
      by_property = PROPERTIES.index_with do |property|
        members = findings.select { |row| row[:property] == property }
        { groups: groups.count { |group| group[:property] == property },
          events: members.map { |row| row[:identity] }.uniq.size,
          statements: members.map { |row| row[:statement_id] }.uniq.size }
      end
      { groups: groups, by_property: by_property, affected_events: findings.map { |row| row[:identity] }.uniq.size,
        affected_statements: findings.map { |row| row[:statement_id] }.uniq.size,
        examined_statements: examined, unclassified_statements: unclassified,
        current_events: @evidence.current_resolved.size, inspected_webpages: @evidence.pages.size,
        scope_webpages: @evidence.total_pages, complete_scope: @evidence.complete_sample?,
        as_of: @evidence.as_of.iso8601(6) }
    end

    private

    # Fail closed on arbitrary JSON, aborts, and malformed shapes. An empty
    # value is a different diagnostic: no extracted entity name to resolve.
    def parse(cache)
      return [] if cache.blank?
      value = JSON.parse(cache)
      return [] if value.nil? || value == []
      entries = value.is_a?(Array) && value.first.is_a?(String) ? [value] : value
      return nil unless entries.is_a?(Array)
      valid = entries.all? do |entry|
        entry.is_a?(Array) && entry.size >= 2 && entry[0].is_a?(String) && entry[0].present? &&
          CLASSES.include?(entry[1]) && entry.drop(2).all? do |link|
            link.is_a?(Array) && link.size == 2 && link.all? { |part| part.is_a?(String) }
          end
      end
      valid ? entries : nil
    rescue JSON::ParserError, TypeError
      nil
    end

    def uris(entry)
      entry.drop(2).map(&:last).reject { |uri| JsonUriWrapper.invalid_uri?(uri) }.uniq
    end
  end
end
