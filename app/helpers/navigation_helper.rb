# frozen_string_literal: true

# One read-only navigation inventory for the sidebar, section tabs and sitemap.
module NavigationHelper
  def navigation_entry(label, path, controllers = [], active: nil, description: nil, new_tab: false)
    { label: label, path: path, active: active.nil? ? Array(controllers).include?(controller_path) : active, description: description, new_tab: new_tab }
  end

  def navigation_sections
    @navigation_sections ||= begin
      health = controller_path == "health_dashboard"
      health_tab = health ? (@tab || "artsdata") : nil
      health_scope = health ? { cohort: @cohort, days: @days }.compact : {}
      websites = controller_path == "websites" && action_name == "index"
      dashboard = websites ? @dashboard : nil
      options = controller_path == "options"
      option_scope = options ? contextual_seedurl_params : {}
      [
        { key: "websites", label: "Websites", icon: "globe", items: [
          navigation_entry("Central Action", websites_path(dashboard: "action"), active: websites && dashboard == "action", description: "Prioritized recommendations across Websites."),
          navigation_entry("Information", websites_path(dashboard: "information"), active: websites && dashboard == "information", description: "Website portfolio and operational metrics."),
          navigation_entry("Inventory", operational_inventory_websites_path, active: controller_path == "websites" && action_name == "operational_inventory"),
          navigation_entry("New Website", new_website_path, active: controller_path == "websites" && %w[new create].include?(action_name))
        ] },
        { key: "health", label: "Health", icon: "health", items: [
          navigation_entry("Operational risk", health_dashboard_path(health_scope.merge(tab: "operations")), active: health_tab == "operations", description: "Recorded refresh, collection and delivery risks."),
          navigation_entry("Ranks", health_dashboard_path(health_scope.merge(tab: "ranks")), active: health_tab == "ranks", description: "Intervention ranks and priority adjustments."),
          navigation_entry("Maps", health_dashboard_path(health_scope.merge(tab: "map")), active: health_tab == "map", description: "Portfolio urgency and importance map."),
          navigation_entry("Audits", health_ranking_audits_path, "health_ranking_audits", description: "Ranking integrity audit history."),
          navigation_entry("Artsdata validation", health_dashboard_path(health_scope.merge(tab: "artsdata")), active: health_tab == "artsdata"),
          navigation_entry("Comprehensive reports", health_portfolio_reports_path(health_scope.slice(:cohort)), "health_portfolio_reports")
        ] },
        { key: "monitoring", label: "Monitoring", icon: "activity", items: [
          navigation_entry("Open incidents", monitoring_path(seedurl: "all", status: "open"), active: controller_path == "monitoring" && @status == "open"),
          navigation_entry("Resolved incidents", monitoring_path(seedurl: "all", status: "resolved"), active: controller_path == "monitoring" && @status == "resolved"),
          navigation_entry("All incidents", monitoring_path(seedurl: "all", status: "all"), active: controller_path == "monitoring" && @status == "all"),
          navigation_entry("Weekly reports", reports_path, "reports"),
          navigation_entry("Monitoring settings", options_path(option_scope.merge(tab: "monitoring")), active: options && @tab == "monitoring")
        ] },
        { key: "data", label: "Data", icon: "database", items: [
          navigation_entry("Webpages", webpages_path(seedurl: "all"), "webpages"),
          navigation_entry("Sources", sources_path(seedurl: "all"), %w[sources source_tests]),
          navigation_entry("Statements", statements_path(seedurl: "all"), "statements"),
          navigation_entry("Console ↗", "#{get_console_url_per_environment}/events", description: "External review and publication workspace.")
        ] },
        { key: "transition", label: "Transition", icon: "transition", items: [
          navigation_entry("Transition report", distillator_shadow_report_path, %w[distillator/shadow_reports distillator/transition_checks distillator/site_transitions]),
          navigation_entry("Batches", distillator_transition_batches_path, "distillator/transition_batches"),
          navigation_entry("Capabilities", distillator_capabilities_path, "distillator/capabilities"),
          navigation_entry("Transition settings", options_path(option_scope.merge(tab: "transition")), active: options && @tab == "transition", description: "Transition configuration and production preflight.")
        ] },
        { key: "system", label: "System", icon: "server", items: [
          navigation_entry("Cache", distillator_cache_index_path, "distillator/cache"),
          navigation_entry("Job queue ↗", sidekiq_web_path, new_tab: true, description: "Sidekiq's own administration interface opens in a separate tab."),
          navigation_entry("Fetch pacing", distillator_fetch_pacing_index_path, "distillator/fetch_pacing"),
          navigation_entry("Databus", databus_index_path, "databus"),
          navigation_entry("Messages", messages_path(seedurl: "all"), "messages"),
          navigation_entry("Test API", test_api_websites_path, active: controller_path == "websites" && action_name == "test_api")
        ] },
        { key: "configuration", label: "Configuration", icon: "settings", items: [
          navigation_entry("Classes", rdfs_classes_path, "rdfs_classes"),
          navigation_entry("Properties", properties_path, "properties"),
          navigation_entry("Exceptions", search_exceptions_path, "search_exceptions"),
          navigation_entry("JSON-LD", jsonld_outputs_path, "jsonld_outputs"),
          navigation_entry("DSL Library", dsl_library_entries_path, "dsl_library_entries"),
          navigation_entry("Preprocessing", preprocessing_policies_path, "preprocessing_policies"),
          *OptionsController::TABS.except("monitoring", "transition").map { |tab, label| navigation_entry(label, options_path(option_scope.merge(tab: tab)), active: options && @tab == tab) }
        ] },
        { key: "sitemap", label: "Sitemap", icon: "sitemap", items: [
          navigation_entry("Sitemap", sitemap_path, "sitemaps", description: "All navigation destinations and Website-context tools.")
        ] }
      ]
    end
  end

  def navigation_site_sections(website)
    return [] unless website
    @navigation_site_sections ||= begin
      health = controller_path == "health"
      health_tab = health && !@health_webpage ? (@health_tab || "condenser") : nil
      site_controller = controller_path == "websites"
      [
        { key: "overview", label: website.name, items: [
          navigation_entry("Overview", website_path(website), active: site_controller && action_name == "show")
        ] },
        { key: "health", label: "Health", items: [
          navigation_entry("Condenser operations", website_health_path(website), active: health_tab == "condenser"),
          navigation_entry("Map", website_health_map_path(website), "health_maps"),
          navigation_entry("Relationships", relationships_website_path(website), "website_relationships"),
          navigation_entry("Refresh diagnostics", website_refresh_diagnostics_path(website), "refresh_diagnostics"),
          navigation_entry("Artsdata validation", website_health_path(website, tab: "artsdata"), active: health_tab == "artsdata"),
          navigation_entry("Journal", website_health_path(website, tab: "journal"), active: health_tab == "journal"),
          navigation_entry("Incidents", monitoring_path(seedurl: website.seedurl), "monitoring")
        ] },
        { key: "webpages", label: "Webpages", items: [navigation_entry("Webpages", webpages_path(seedurl: website.seedurl), "webpages")] },
        { key: "sources", label: "Sources", items: [navigation_entry("Sources", website_sources_index_path(website), %w[sources source_tests])] },
        { key: "statements", label: "Statements", items: [navigation_entry("Statements", statements_path(seedurl: website.seedurl), "statements")] },
        { key: "events", label: "Events", items: [
          navigation_entry("Event webpages", webpages_path(seedurl: website.seedurl, rdfs_class: "Event")),
          navigation_entry("Compare Events", website_event_reviews_path(website), "event_reviews"),
          navigation_entry("Guided Review", website_guided_review_path(website), "guided_reviews"),
          navigation_entry("Bilingual pairing", check_pairing_website_path(website), active: site_controller && action_name == "check_pairing"),
          navigation_entry("Event lifecycle", website_path(website, anchor: "saved-event-lifecycle")),
          navigation_entry("Entity linking", website_entity_linking_path(website), %w[entity_linking entity_linking/locations entity_linking/places entity_linking/decisions]),
          navigation_entry("Resources", website_all_resources_path(website.seedurl), "resources")
        ] },
        { key: "operations", label: "Operations", items: [
          navigation_entry("ResourceLists", webpages_path(seedurl: website.seedurl, rdfs_class: "ResourceList", scope: "all")),
          navigation_entry("Discovery and refresh", website_path(website, anchor: "resource-list-refresh")),
          navigation_entry("Export / JSON-LD", graphs_website_path(seedurl: website.seedurl), "graphs"),
          navigation_entry("Transition evidence", distillator_shadow_report_site_path(website), active: controller_path == "distillator/shadow_reports" && action_name == "show"),
          navigation_entry("Delivery messages", messages_path(seedurl: website.seedurl), "messages")
        ] },
        { key: "settings", label: "Settings", items: [navigation_entry("Settings", edit_website_path(website), active: site_controller && %w[edit update].include?(action_name))] },
        { key: "console", label: "Console ↗", items: [navigation_entry("Console ↗", "#{get_console_url_per_environment}/events?#{ { seedurl: website.seedurl }.to_query }")] }
      ]
    end
  end

  def navigation_site_workspace?(website)
    return false unless website
    return false if %w[health_dashboard health_portfolio_reports health_ranking_audits sitemaps options].include?(controller_path)
    return false if controller_path == "websites" && %w[index new create operational_inventory test_api].include?(action_name)
    return false if controller_path == "distillator/shadow_reports" && action_name == "index"
    navigation_site_sections(website).any? { |section| section[:items].any? { |item| item[:active] } } ||
      current_transition_website.present?
  end

  def navigation_current_section(website = nil)
    if navigation_site_workspace?(website)
      local = navigation_site_sections(website).find { |section| section[:items].any? { |item| item[:active] } }
      key = case local&.fetch(:key)
      when "health" then "health"
      when "webpages", "sources", "statements", "events" then "data"
      when "operations" then controller_path.start_with?("distillator/") ? "transition" : "system"
      else "websites"
      end
      return navigation_sections.find { |section| section[:key] == key }
    end
    navigation_sections.find { |section| section[:items].any? { |item| item[:active] } } || navigation_sections.first
  end

  def navigation_link(item, **options)
    options[:aria] = { current: "page" } if item[:active]
    options.merge!(target: "_blank", rel: "noopener noreferrer", data: { turbo: false }) if item[:new_tab]
    link_to(item[:label], item[:path], options)
  end

  def navigation_tab(item)
    if item[:active] && controller_path == "health" && !@health_webpage
      tag.span(item[:label], aria: { current: "page" })
    else
      navigation_link(item)
    end
  end

  # Small, self-contained line icons avoid loading a second icon library.
  def navigation_icon(key)
    paths = {
      "globe" => "M12 2a10 10 0 1 0 0 20a10 10 0 0 0 0-20 M2 12h20 M12 2a16 16 0 0 1 0 20 M12 2a16 16 0 0 0 0 20",
      "health" => "M3 12h4l2-5 4 10 2-5h6 M3 12a5 5 0 0 1 9-5a5 5 0 0 1 9 5l-9 9-9-9",
      "activity" => "M2 12h5l3-8 4 16 3-8h5",
      "database" => "M3 6a9 4 0 1 0 18 0a9 4 0 1 0-18 0 M3 6v12a9 4 0 0 0 18 0V6 M3 12a9 4 0 0 0 18 0",
      "transition" => "M4 7h16l-4-4 M20 17H4l4 4 M20 7l-4 4 M4 17l4-4",
      "server" => "M3 3h18v7H3z M3 14h18v7H3z M7 6.5h.01 M7 17.5h.01",
      "settings" => "M12 8a4 4 0 1 0 0 8a4 4 0 0 0 0-8 M12 2v3 M12 19v3 M2 12h3 M19 12h3 M5 5l2 2 M17 17l2 2 M19 5l-2 2 M7 17l-2 2",
      "sitemap" => "M9 2h6v5H9z M3 17h6v5H3z M15 17h6v5h-6z M12 7v5 M6 17v-5h12v5"
    }
    tag.svg(tag.path(d: paths.fetch(key), fill: "none", stroke: "currentColor", "stroke-width": 1.6, "stroke-linecap": "round", "stroke-linejoin": "round"),
      viewBox: "0 0 24 24", width: 20, height: 20, aria: { hidden: true }, class: "condenser-sidebar__icon")
  end
end
