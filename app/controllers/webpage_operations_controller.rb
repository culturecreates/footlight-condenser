class WebpageOperationsController < ApplicationController
  before_action :set_webpage
  before_action :reject_archived_event_refresh, only: [:refetch_source, :refresh_statements]

  # Configuration is separate from the legacy Webpage API.
  # Saving this form never fetches, imports, or publishes.
  def configure_virtual_collection
    @webpage.with_lock do
      unless @webpage.rdfs_class&.name == "ResourceList"
        raise ArgumentError, "JSON collections require a ResourceList"
      end
      collection = Distillator::VirtualDocumentCollection.lock.find_by(resource_list_id: @webpage.id)
      case params[:collection_mode]
      when "enabled"
        if collection
          if params.key?(:record_id_key) && params[:record_id_key] != collection.id_key
            raise ArgumentError, "The record identity field cannot be changed for a registered JSON collection"
          end
          collection.update!(scheduled_single_array: true)
        else
          key = params[:record_id_key]
          unless key.is_a?(String) && key.present?
            raise ArgumentError, "Enter the JSON record identity field"
          end
          collection = Distillator::VirtualDocumentCollection.create!(website: @webpage.website, resource_list: @webpage,
            source_url: @webpage.url, id_key: key, scheduled_single_array: true)
        end
        if params[:canonical_head_template].present? || params[:canonical_path_prefix].present?
          collection.configure_canonical_identity!(head_template: params[:canonical_head_template],
            path_prefix: params[:canonical_path_prefix], adopt_existing: params[:adopt_existing_virtual_identities] == "1")
        end
      when "canonical_identity"
        raise ArgumentError, "No JSON collection is configured" unless collection
        collection.configure_canonical_identity!(head_template: params[:canonical_head_template],
          path_prefix: params[:canonical_path_prefix], adopt_existing: params[:adopt_existing_virtual_identities] == "1")
      when "paused"
        raise ArgumentError, "No JSON collection is configured" unless collection
        collection.update!(scheduled_single_array: false)
      else
        raise ArgumentError, "Choose whether to enable or pause JSON collection refresh"
      end
    end
    message = case params[:collection_mode]
    when "enabled" then "JSON collection enabled. Refresh the collection to acquire its records."
    when "canonical_identity" then "Canonical identity resolution configured. Refresh to resolve records independently."
    else "JSON collection paused. Existing records, Statements and generations are retained."
    end
    finish(notice: message)
  rescue ActiveRecord::RecordInvalid, ArgumentError => error
    redirect_to edit_webpage_path(@webpage, return_to: safe_return_to_param, anchor: "virtual-collection-configuration"),
      status: :see_other, alert: error.message
  end

  def refetch_source
    if virtual_collection
      return finish(alert: "Virtual JSON documents are refreshed through their collection; no independent source fetch was made.")
    end
    result = refetch
    if usable_source?(result)
      finish(notice: "Source refetched. Statement results were kept.")
    else
      finish(alert: (result[:refetch_error] || "Source refetch failed. See the latest fetch attempt in Source and extraction."))
    end
  end

  def refresh_statements
    if (collection = virtual_collection)
      unless collection.scheduled_single_array?
        return finish(alert: "JSON collection refresh is paused. Enable it in ResourceList settings.")
      end
      unless collection.resource_list_id == @webpage.id && @webpage.website.operational_status == "active"
        return finish(alert: "Refresh the active JSON collection instead of an individual virtual document.")
      end
      job = RefreshWebpageJob.perform_later(@webpage.id, "resource_list")
      return finish(alert: "JSON collection refresh could not be queued.") unless job
      return finish(notice: "JSON collection refresh queued; its verified generation will supply Event refreshes.")
    end
    forced = params[:refetch] == "true"
    if forced
      result = refetch
      unless usable_source?(result)
        message = result[:refetch_error] || "Source refetch failed."
        return finish(alert: "#{message} Statement extraction did not run.")
      end
    end

    page_fetch = extraction_page_fetch
    errors = refresh_service.call(webpage: @webpage, default_language: @webpage.website.default_language,
      sources: sources, page_fetch: page_fetch)
    primary = page_fetch.result&.fetch(:fetch_provenance, nil)
    input = case primary&.fetch(:usage, nil)
    when "cached" then "The primary source came from Condenser’s cache."
    when "fetched"
      if primary[:backend] == "legacy"
        "Condenser fetched the primary response through Wringer. Upstream cache reuse is unknown."
      else
        "The primary source was fetched."
      end
    else "No primary source response was used or recorded. The DSL may use other inputs."
    end
    if errors.any?
      finish(alert: "Statement extraction reported #{helpers.pluralize(errors.size, 'error')}. #{input}")
    else
      finish(notice: "Statement refresh completed. #{input}")
    end
  end

  def reconcile_urls
    if virtual_collection
      return finish(alert: "Virtual JSON discovery and import are verified together during collection refresh.")
    end
    created = @webpage.with_lock do
      snapshot = Distillator::TransitionEventInventory.new(as_of: Time.current).snapshot_for(@webpage)
      unless @webpage.rdfs_class&.name == "ResourceList" && snapshot[:status] == "event"
        reason = snapshot[:extraction_reason] || snapshot[:reason] || :other_class
        return finish(alert: Distillator::ResourceListReadiness.guidance(reason).fetch(:message))
      end

      AddWebpagesJob.perform_now(@webpage.id, selected_only: true, refresh_new: false,
        expected_discovery: { website_id: @webpage.discovery_target_website_id || @webpage.website_id,
          contents_digest: snapshot.fetch(:contents_digest) })
    end
    message = created.empty? ? "Discovery complete. No new webpages to create." : "Imported #{helpers.pluralize(created.size, 'new webpage')}."
    finish(notice: message)
  rescue AddWebpagesJob::InvalidResourceListError
    finish(alert: "The ResourceList changed during reconciliation. Verify its statements and try again.")
  end

  private

  def reject_archived_event_refresh
    if @webpage.virtual_replaced_by_id.present?
      return finish(alert: "Superseded HTML Event retained for inspection; refresh its virtual collection instead.")
    end
    return unless @webpage.archived_event?

    finish(alert: "Archived Event Webpage retained for inspection; refresh is disabled.")
  end

  def set_webpage
    @webpage = Webpage.find(params[:id])
  end

  def virtual_collection
    Distillator::VirtualDocumentScheduling.root_for(@webpage) || Distillator::VirtualDocumentScheduling.member_for(@webpage)
  end

  def refresh_service
    @refresh_service ||= Statements::RefreshWebpageStatementsService.new(
      refresh_helper: StatementsHelper.build_refresh_proxy(context: helpers, cookies: request.cookies.with_indifferent_access, logger: logger)
    )
  end

  def sources
    @sources ||= Statements::RefreshWebpageStatementsService.sources_for_webpage(@webpage,
      default_language: @webpage.website.default_language)
  end

  def extraction_page_fetch
    @page_fetch ||= Statements::PageFetch.new(render_js: sources.any?(&:render_js?), scrape_options: {})
  end

  def refetch
    unless @webpage.url.to_s.match?(%r{\Ahttps?://}i) && Distillator::FetchGuard.check_url(@webpage.url).allowed?
      return { status: :abort, refetch_error: "This webpage does not have an allowed HTTP source URL." }
    end

    Dsl::Core::AlgorithmRunner.new(url: @webpage.url, tracer: Dsl::Tracing::NullTracer.new, scrape_options: {
      force_scrape: true, website: @webpage.website, page_fetch: extraction_page_fetch
    }).refetch_source
  rescue Addressable::URI::InvalidURIError, URI::InvalidURIError
    { status: :abort, refetch_error: "The source URL is invalid." }
  end

  def usable_source?(result)
    result[:status] == :ok && result[:body].is_a?(String) && result[:body].present?
  end

  def finish(**flash)
    redirect_to webpage_path(@webpage, return_to: safe_return_to_param, anchor: "webpage-source-extraction"),
      status: :see_other, **flash
  end
end
