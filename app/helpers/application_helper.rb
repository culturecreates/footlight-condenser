module ApplicationHelper
  include AdminTableHelper

  def development_build_label
    return unless Rails.env.development?

    build = Rails.application.config.x.development_build_identity
    return "Development · build unknown" unless build.is_a?(Hash)

    "Development · #{File.basename(build[:worktree])} · #{build[:short_revision] || 'unknown'}#{' *' if build[:tracked_changes] == 'modified'}"
  end

  def development_build_details
    return unless Rails.env.development?

    build = Rails.application.config.x.development_build_identity
    return "Boot checkout unavailable" unless build.is_a?(Hash)

    db = ActiveRecord::Base.connection_pool.with_connection do |connection|
      raw = connection.raw_connection
      { database: raw.db, host: raw.host, port: raw.port }
    end
    [
      "Worktree: #{build[:worktree]}",
      "Branch: #{build[:branch]}",
      "Boot revision: #{build[:revision] || 'unknown'}",
      "Tracked changes at boot: #{build[:tracked_changes]}",
      "Booted: #{build[:booted_at]}",
      "Connected database: #{db[:database]}",
      "PostgreSQL: #{db[:host].presence || 'unknown host'}:#{db[:port].presence || 'unknown port'}",
      "Development reloads may change code after boot; restart to confirm the checkout."
    ].join("\n")
  rescue ActiveRecord::ConnectionNotEstablished, PG::Error
    "Worktree: #{build[:worktree]}\nBoot revision: #{build[:revision] || 'unknown'}\nDatabase connection unavailable"
  end

  def webpage_url_link(url, label: nil, **options)
    text = label || url.to_s
    return ERB::Util.html_escape(text) unless external_http_url?(url)

    link_to text, url, target: "_blank", rel: "noopener noreferrer",
      class: class_names("webpage-url-link", options.delete(:class)), **options
  end

  # Resolve the public RDF identity for operator navigation, not an HTML source URL.
  def public_resource_url(rdf_uri)
    url = JsonldGenerator.full_uri(rdf_uri.to_s)
    url if external_http_url?(url)
  end

  def link_webpage_urls(value)
    parts = value.to_s.split(%r{(https?://[^\s<>"'`\\]+)})
    safe_join(parts.each_with_index.map do |part, index|
      next part if index.even?
      # Quoted URL values, such as strings in JSON, keep their exact contents.
      quoted = parts[index - 1].end_with?('"') && parts[index + 1]&.start_with?('"')
      url = quoted ? part : webpage_url_without_prose_punctuation(part)
      safe_join([webpage_url_link(url), part[url.length..]])
    end)
  end

  # Configuration and copy-source forms deliberately retain the complete inventory.
  def list_of_websites
    @list_of_websites ||= Website.all.order(:name)
  end

  def operational_website_choices(selected_id = nil)
    relation = OperatorWebsiteScope.relation
    relation = relation.or(Website.where(id: selected_id)) if selected_id.present?
    relation.order(:name, :id)
  end

  def operational_website_options(selected_seedurl = nil)
    sites = OperatorWebsiteScope.relation.order(:name, :id).to_a
    options = [["All operational websites", "all"]] + sites.map { |site| ["#{site.name} (#{site.seedurl})", site.seedurl] }
    if selected_seedurl.present? && selected_seedurl != "all" && !sites.any? { |site| site.seedurl == selected_seedurl }
      site = Website.find_by(seedurl: selected_seedurl)
      options << [site ? "#{site.name} (#{site.seedurl}) — explicit selection" : selected_seedurl, selected_seedurl]
    end
    options
  end

  def active_cache_links_for(url, include_fragment: false, mode: nil, website: nil, website_id: nil)
    links = Distillator::CacheLinkResolver.call(
      url: url,
      include_fragment: include_fragment,
      mode: mode,
      website: website,
      website_id: website_id
    )
    alternate_url = cookies.signed[:wringer_inspection_url]
    if alternate_url.present? && alternate_url != wringer_navigation_url && url.to_s.match?(%r{\Ahttps?://})
      alternate_link = alternate_wringer_cache_link(alternate_url, url, include_fragment: include_fragment)
      links[:secondary_links] << alternate_link if alternate_link
    end
    links
  end

  def cache_inspection_links(url, website: nil)
    Distillator::InspectionLinks.call(url: url, website: website, payload: active_cache_links_for(url, website: website))
  end

  def distillator_refresh_preview_url_for(url, include_fragment: false)
    params = { uri: url.to_s }
    params[:include_fragment] = true if include_fragment
    "/distillator/cache/preview?#{params.to_query}"
  end

  def sortable(column, label = nil)
    admin_sortable(column, label)
  end

  def contextual_seedurl_params
    website = transition_context_website
    return {} unless website.present?

    { seedurl: website.seedurl }
  end

  def header_navigation_link(label, path, section:, action: nil, **html_options)
    if Array(section).include?(controller_path) && (action.nil? || action == action_name)
      html_options[:aria] = { current: "page" }
    end
    link_to(label, path, html_options)
  end

  def contextual_webpages_path
    webpages_path(contextual_seedurl_params)
  end

  def contextual_sources_path
    context = contextual_seedurl_params
    sources_path(context.present? ? Sources::IndexQuery::WEBSITE_DEFAULTS.merge(context) : {})
  end

  def website_sources_index_path(website)
    sources_path(Sources::IndexQuery::WEBSITE_DEFAULTS.merge(seedurl: website.seedurl))
  end

  def contextual_statements_path
    statements_path(contextual_seedurl_params)
  end

  def contextual_console_url
    url = "#{get_console_url_per_environment}/events"
    context = contextual_seedurl_params
    context.present? ? "#{url}?#{context.to_query}" : url
  end

  def operator_return_to_params(path = request.fullpath)
    preserved_return_to_params(path)
  end

  def operator_status_hint(label, explanation)
    tag.span(label, class: "website-status-hint", title: explanation, tabindex: "0",
      aria: { label: "#{label}. #{explanation}" })
  end

  def operator_rollout_badge(website_or_mode)
    state = operator_rollout_state(website_or_mode)
    content_tag(:span, state[:label], class: "rollout-badge #{state[:css_class]}")
  end

  def operator_rollout_explanation(website_or_mode)
    operator_rollout_state(website_or_mode)[:description]
  end

  def operator_active_backend_badge(rollout_or_cache)
    state = operator_active_backend_state(rollout_or_cache)
    content_tag(:span, state[:label], class: "active-backend-badge #{state[:css_class]}")
  end

  def operator_active_backend_label(rollout_or_cache)
    Distillator::RolloutCopy.active_backend_label(normalize_rollout_state(rollout_or_cache))
  end

  def operator_rollout_next_step(rollout_or_cache)
    Distillator::RolloutCopy.next_step(normalize_rollout_state(rollout_or_cache))
  end

  def operator_active_backend_state(rollout_or_cache)
    rollout_key = normalize_rollout_state(rollout_or_cache)

    case rollout_key
    when :active
      { key: :active, label: "Production: Condenser", css_class: "active-backend-badge-active" }
    when :shadow
      { key: :shadow, label: "Production: Wringer", css_class: "active-backend-badge-shadow" }
    when :replay
      { key: :replay, label: "Production: Condenser", css_class: "active-backend-badge-replay" }
    else
      { key: :legacy, label: "Production: Wringer", css_class: "active-backend-badge-legacy" }
    end
  end

  def operator_rollout_state(website_or_mode)
    key = normalize_rollout_state(website_or_mode)
    Distillator::RolloutCopy.state(key).merge(key: key)
  end

  def transition_context_website
    return nil if %w[health_dashboard health_portfolio_reports health_ranking_audits sitemaps].include?(controller_path)
    # A cache URL can belong to another site than the last navigation cookie.
    # Unknown or ambiguous ownership must not inherit that unrelated context.
    return current_transition_website if controller_path == "distillator/cache"

    @transition_context_website ||=
      begin
        direct = current_transition_website
        if direct.present?
          direct
        else
          seedurl = params[:seedurl].presence || cookies[:seedurl].presence
          if seedurl.blank? || seedurl == "all"
            nil
          else
            Website.find_by(seedurl: seedurl)
          end
        end
      end
  end

  def show_transition_context?
    return false if %w[distillator/transition_checks distillator/transition_batches distillator/site_transitions].include?(controller_path)

    transition_context_website.present? && !(%w[websites webpages sources statements].include?(controller_name) && action_name == "show")
  end

  def suppress_operator_context_card?
    return true if controller_path == "distillator/transition_batches"
    (%w[websites webpages statements].include?(controller_name) && action_name == "show") ||
      (%w[distillator/shadow_reports distillator/transition_checks distillator/transition_batches distillator/site_transitions].include?(controller_path) && action_name == "show")
  end

  def transition_context_summary(website)
    # Recorded state only: readiness, diagnostics and controls belong on their
    # dedicated pages, not in this reference infobox.
    run = website.latest_transition_run
    completed = run&.status == "completed" ? run : website.latest_completed_transition_run
    links = [{ label: "Website transition", path: website_path(website, anchor: "website-transition") }]
    if completed
      links << { label: "Comparison ##{completed.id}", path: distillator_shadow_report_site_path(website, run_id: completed.id) }
    else
      links << { label: "Transition report", path: distillator_shadow_report_site_path(website) }
    end
    if run && run.status != "completed"
      links << { label: "View run ##{run.id}", path: distillator_transition_check_path(run) }
    end
    { mode: operator_rollout_state(website).fetch(:label), backend: operator_active_backend_label(website),
      check_label: run ? "Run ##{run.id}: #{run.status.humanize}" : "Not run yet", links: links }
  end

  def current_wringer_status_text
    [current_wringer_status.status_label, current_wringer_status.status_detail].compact.join(" - ")
  end

  def wringer_navigation_url
    Distillator::WringerReachability.new(base_url: current_wringer_status.legacy_lookup_base_url).display_url
  end

  private

  def webpage_url_without_prose_punctuation(token)
    url = token.sub(/[.,;:!?]+\z/, "")
    brackets = { ")" => "(", "]" => "[", "}" => "{" }
    while (opening = brackets[url[-1]]) && url.count(url[-1]) > url.count(opening)
      url = url[0...-1].sub(/[.,;:!?]+\z/, "")
    end
    url
  end

  def external_http_url?(url)
    uri = URI.parse(url.to_s)
    %w[http https].include?(uri.scheme) && uri.host.present?
  rescue URI::InvalidURIError
    false
  end

  def alternate_wringer_cache_link(base_url, url, include_fragment:)
    key = Distillator::WringerUrlKey.legacy(url, include_fragment: include_fragment)
    { label: "Inspect alternate Wringer cache",
      url: Distillator::CacheLinkResolver.wringer_inspection_url(base_url: base_url, uri_key: key.uri_key) }
  rescue URI::InvalidURIError, Addressable::URI::InvalidURIError
    nil
  end

  def current_transition_website
    return @health_website if instance_variable_defined?(:@health_website) && @health_website&.persisted?
    return @website if instance_variable_defined?(:@website) && @website&.persisted?
    return @webpage.website if instance_variable_defined?(:@webpage) && @webpage&.website&.persisted?
    return @source.website if instance_variable_defined?(:@source) && @source&.website&.persisted?
    return @statement.webpage.website if instance_variable_defined?(:@statement) && @statement&.webpage&.website&.persisted?

    nil
  end

  def normalize_rollout_state(website_or_mode)
    raw_mode =
      case website_or_mode
      when nil
        nil
      when Hash
        website_or_mode[:rollout_mode] ||
          website_or_mode["rollout_mode"] ||
          website_or_mode[:mode] ||
          website_or_mode["mode"]
      else
        if website_or_mode.respond_to?(:distillator_mode)
          website_or_mode.distillator_mode
        elsif website_or_mode.respond_to?(:rollout_mode)
          website_or_mode.rollout_mode
        elsif website_or_mode.respond_to?(:mode)
          website_or_mode.mode
        else
          website_or_mode
        end
      end

    Distillator::RolloutCopy.normalize(raw_mode)
  end

  def current_wringer_status
    @current_wringer_status ||= Distillator::WringerEndpoint.current
  end

end
