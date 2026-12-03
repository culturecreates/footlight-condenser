module Health
  # Configuration facts only. Never fetch, extract, create Statements or grant
  # import authority. Neutral templates can supply shared Event requirements;
  # their existence does not prove independent bilingual extraction or pairing.
  class ConfigurationReadiness
    def self.call(website:) = new(website).call

    def initialize(website)
      @website = website
      @sources = {}
    end

    def call
      pairing = @website.auto_pair_events? || @website.resource_list_language_mode == "bilingual"
      languages = if pairing
        %w[en fr]
      elsif @website.resource_list_language_mode == "single"
        [@website.default_language.to_s.downcase]
      else
        (@website.webpages.event_pages.distinct.pluck(:language).map { |v| v.to_s.downcase } + [@website.default_language.to_s.downcase]).uniq
      end.reject(&:blank?)
      lists = Distillator::TransitionEventInventory.list_pages(@website.id).includes(:website).select do |page|
        ResourceLists::DiscoveryClass.coordinated_event_list?(page)
      end
      missing_lists = languages - lists.map { |page| page.language.to_s }.uniq
      issues = []
      languages.each do |language|
        %w[Title Dates].each do |label|
          item = requirement(@website, "Event", language, label)
          issues << item unless item[:state] == "configured"
        end
        locations = %w[Location VirtualLocation].map { |label| requirement(@website, "Event", language, label) }
        unless locations.any? { |item| item[:state] == "configured" }
          issues << locations.first.merge(label: "Location or VirtualLocation", state: locations.any? { |item| item[:state] == "ambiguous" } ? "ambiguous" : "missing")
        end
      end
      if pairing
        lists.select { |page| languages.include?(page.language.to_s) }.each do |page|
          ResourceLists::GroupTest::REQUIRED_LABELS.each do |label|
            item = requirement(page.website, "ResourceList", page.language.to_s, label)
            issues << item.merge(webpage_id: page.id) unless item[:state] == "configured"
          end
        end
      end
      single_pairing = pairing && @website.resource_list_language_mode == "single"
      configured = missing_lists.empty? && issues.empty?
      { basis: "persisted_configuration_only", required_languages: languages, pairing_requested: pairing,
        configured: configured, ready: configured && !single_pairing, verified: false,
        state: configured ? (single_pairing ? "language_mode_restricts_pairing" : "configured_unverified") : "missing_or_ambiguous_prerequisites",
        missing_resource_list_languages: missing_lists, source_issues: issues,
        language_mode_restricts_pairing: single_pairing,
        import_authorized: false, reason: "Readiness does not establish source response validity, correspondence or publication safety." }
    end

    private

    def requirement(owner, klass, language, label)
      templates = (@sources[owner.id] ||= owner.sources.where(selected: true).includes(property: :rdfs_class).to_a)
        .select { |source| source.property.rdfs_class.name == klass && source.property.label == label }
      exact = templates.select { |source| source.language.to_s == language }
      eligible = exact.any? ? exact : templates.select { |source| source.language.nil? || source.language == "" }
      state = if eligible.empty?
        "missing"
      elsif eligible.many?
        "ambiguous"
      elsif !valid_dsl?(eligible.first)
        "invalid_dsl"
      else
        "configured"
      end
      { owner_website_id: owner.id, owner_seedurl: owner.seedurl, rdfs_class: klass, language: language,
        label: label, state: state, source_ids: eligible.map(&:id) }
    end

    def valid_dsl?(source)
      return false if source.algorithm_value.blank?
      steps = Dsl::LibraryExpander.call(source.algorithm_value).fetch(:steps)
      return false if steps.empty?
      if source.property.label == "RDF Class" && steps.first.start_with?("manual=")
        return steps.one? && steps.first.delete_prefix("manual=").strip == "Event"
      end
      true
    rescue Dsl::LibraryExpander::Error
      false
    end
  end
end
