# frozen_string_literal: true

module Distillator
  # Bounded, read-only projection of real saved associations. No new graph
  # storage, fetching, mutation or eligibility policy. Each focus is scoped.
  class WebsiteRelationships
    LIMIT = 8

    def initialize(website, routes:)
      @website, @routes = website, routes
    end

    def call(type:, id: nil)
      case type
      when "website"
        raise ArgumentError if id.present?
        website_node
      when "source"
        source_node(@website.sources.find(id))
      when "webpage"
        webpage_node(@website.webpages.find(id))
      when "statement"
        statement_node(Statement.where(webpage_id: @website.webpages.select(:id)).find(id))
      else
        raise ArgumentError, "Unsupported relationship focus"
      end
    end

    private

    def website_node
      lists = TransitionEventInventory.list_pages(@website.id)
      { title: @website.name.presence || @website.seedurl, type: "Website",
        detail: @website.operational_status.humanize,
        inspect_path: @routes.website_path(@website),
        groups: [
          group("Event webpages", @website.webpages.event_pages, @routes.webpages_path(seedurl: @website.seedurl, rdfs_class: "Event")) { |row| page_link(row) },
          group("ResourceLists targeting this Website", lists, @routes.lists_path(seedurl: @website.seedurl)) { |row| page_link(row) },
          group("Sources", @website.sources.includes(:property), @routes.sources_path(seedurl: @website.seedurl)) { |row| source_link(row) },
          group("Refresh cycles", @website.refresh_cycles, @routes.website_path(@website, anchor: "website-transition-workflow")) do |row|
            { label: "##{row.id} · #{row.operation_kind.humanize} · #{row.status.humanize}",
              inspect_path: @routes.website_path(@website, anchor: "website-transition-workflow") }
          end
        ] }
    end

    def source_node(source)
      statements = source.statements.where(webpage_id: @website.webpages.select(:id))
      { title: source.property.label, type: "Source", detail: "##{source.id} · #{source.language.presence || 'Shared'} · default #{source.selected? ? 'selected' : 'unselected'}",
        inspect_path: @routes.source_path(source), groups: [
          group("Statements using this Source", statements, @routes.statements_path(seedurl: @website.seedurl, source: source.id, event_state: "all")) { |row| statement_link(row) },
          group("Webpages using this Source", @website.webpages.where(id: statements.select(:webpage_id)), @routes.webpages_path(seedurl: @website.seedurl)) { |row| page_link(row) }
        ] }
    end

    def webpage_node(page)
      siblings = @website.webpages.where(rdf_uri: page.rdf_uri).where.not(id: page.id) if page.rdf_uri.present? && !page.resource_list_identity_pending?
      { title: page.url, type: page.rdfs_class.name, detail: "##{page.id} · #{page.language} · #{page.rdf_uri}",
        inspect_path: @routes.webpage_path(page), groups: [
          group("Statements", page.statements.includes(source: :property), @routes.statements_path(seedurl: @website.seedurl, rdf_uri: page.rdf_uri, event_state: "all")) { |row| statement_link(row) },
          group("Sources used on this webpage", @website.sources.where(id: page.statements.select(:source_id)).includes(:property), @routes.sources_path(seedurl: @website.seedurl)) { |row| source_link(row) },
          group("Other webpages with the same saved RDF URI", siblings || @website.webpages.none, @routes.webpages_path(seedurl: @website.seedurl)) { |row| page_link(row) },
          { label: "Website relationships", count: 1 + (page.discovery_target_website_id.present? ? 1 : 0),
            children: [website_link(page.website, "Owner"), (website_link(page.discovery_target_website, "Discovery target") if page.discovery_target_website_id.present?)].compact }
        ] }
    end

    def statement_node(statement)
      links = [page_link(statement.webpage)]
      links << source_link(statement.source) if statement.source.website_id == @website.id
      { title: statement.source.property.label, type: "Statement", detail: "##{statement.id} · #{statement.status} · #{statement.selected_individual? ? 'selected' : 'unselected'}#{' · manual' if statement.manual?}",
        inspect_path: @routes.statement_path(statement), groups: [{ label: "Webpage and Source", count: links.size, children: links }] }
    end

    def group(label, relation, all_path)
      { label: label, count: relation.count, all_path: all_path,
        children: relation.reorder(id: :desc).limit(LIMIT).map { |record| yield record } }
    end

    def focus_path(type, row, website_id = @website.id)
      @routes.relationships_website_path(website_id, focus: type, focus_id: row.id)
    end

    def page_link(row)
      { label: "#{row.language} · #{row.url}", focus_path: focus_path("webpage", row, row.website_id),
        inspect_path: @routes.webpage_path(row) }
    end

    def source_link(row)
      { label: "#{row.property.label} · #{row.language.presence || 'Shared'} · ##{row.id}",
        focus_path: focus_path("source", row), inspect_path: @routes.source_path(row) }
    end

    def statement_link(row)
      { label: "#{row.source.property.label} · #{row.status} · ##{row.id}",
        focus_path: focus_path("statement", row), inspect_path: @routes.statement_path(row) }
    end

    def website_link(row, relation)
      { label: "#{relation}: #{row.name.presence || row.seedurl}", focus_path: @routes.relationships_website_path(row),
        inspect_path: @routes.website_path(row) }
    end
  end
end
