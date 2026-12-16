# Converts data into a graph using RDF.rb
class GraphsController < ApplicationController
  skip_before_action :authenticate, only: [:webpage_event, :webpage_event_artsdata]


  require 'json/ld'

  # Speed up loading remote JSON-LD context for schema.org
  # def preload_context
  #   begin
  #     ctx = JSON::LD::Context.new().parse('https://schema.org/docs/jsonldcontext.jsonld')
  #     JSON::LD::Context.add_preloaded('http://schema.org/', ctx)
  #     logger.info("Loaded ")
  #   rescue JSON::LD::JsonLdError::LoadingRemoteContextFailed => e
  #     logger.error({ error: "LoadingRemoteContextFailed http://schema.org" })
  #   end
  # end

  # Old GET links now lead to read-only inspection. Only an explicit POST
  # may create an identified publication obligation.
  def website_queue
    website = Website.find_by!(seedurl: params[:seedurl])
    return redirect_to graphs_website_path(seedurl: website.seedurl) if request.get?

    override = params[:override_inactive] == "1"
    actor = if override && ActionController::HttpAuthentication::Basic.has_basic_credentials?(request)
      ActionController::HttpAuthentication::Basic.user_name_and_password(request).first
    end
    cycle = Distillator::RefreshCycle.request_publication!(website: website, root_url: 'https://footlight-condenser.herokuapp.com',
      override_inactive: override, actor: actor, reason: params[:override_reason])
    redirect_to website_path(website), notice: "Queued Artsdata publication #{cycle.id} for #{website.seedurl}."
  rescue Distillator::PublicationPolicy::Denied => error
    render plain: error.message, status: :forbidden
  end

  # Load the website dump and manually go step by step to publish to Artsdata
  def website
    @site = params[:seedurl]
    @publication_website = Website.find_by(seedurl: @site)
    event_controller = EventsController.new
    @publishable = event_controller.publishable_events(@site)
    if ENV["EXPORT_DEBUG"].present?
      Rails.logger.warn("[EXPORT_DEBUG] GraphsController.website seedurl=#{@site} publishable_events_count=#{@publishable.size}")
    end
    @dump = JsonldGenerator.dump_events(@publishable)
  end

  # GET /graphs/webpage/event-artsdata?url=  
  # GET /graphs/webpage/event-artsdata?rdf_uri=
  def webpage_event_artsdata 
    @dump = if params[:url]
              webpage = pages_for_source_url(CGI.unescape(params[:url]))
              return head :conflict if webpage.size > 1
              JsonldGenerator.dump_events([webpage.first&.rdf_uri])
            elsif params[:rdf_uri]
              JsonldGenerator.dump_events([params[:rdf_uri]])
            else
              {error: 'No URL or RDF URI provided'}
            end
    render inline: @dump, content_type: 'application/ld+json' 
  end

  # GET /graphs/webpage/event?url=
  # Used by Footlight Code Snippet installed on client webpages
  def webpage_event
    webpage = pages_for_source_url(CGI.unescape(params[:url]))
    return head :conflict if webpage.size > 1
    
    if webpage.first&.jsonld_output_id != 1
      frame = webpage.first&.jsonld_output&.frame

      if webpage.count.positive?
        resource = Resource.new(webpage.first.rdf_uri)
        main_language = webpage.first.language
        statements = resource.statements.map { |n,v| v}
        main_class = resource.rdfs_class
        problem_statements = helpers.missing_required_properties(statements)
        if problem_statements.blank?
          @google_jsonld = JsonldGenerator.convert(statements, main_language, main_class, frame)
        else
          problems_summary =
            problem_statements
            .map { |s| s[:label] }
            .join(', ')
          @google_jsonld = {
            'message' => "Event needs review in Footlight console. Issues with #{problems_summary}." 
          }.to_json
        end
      else
        @google_jsonld = {
          'message' => 'Webpage fits URL pattern but has no events in the Footlight console.' 
        }.to_json
      end
    else
      @google_jsonld = {'message' => 'Webpage is set to jsonld_output_id = 1 which means to not output any JSON-LD'}.to_json
    end
    logger.info("### Code Snippet Call /graphs/webpage/event?url=#{params[:url]}")
    respond_to do |format|
      format.html {}
      format.jsonld { render inline: @google_jsonld, content_type: 'application/ld+json' }
    end
  end

  private

  # Public URL-only lookups keep returning the original live website when a
  # QA copy shares the same URL. Explicit website_id enables QA inspections.
  # A URL ambiguous across *live* sites must not silently choose .first.
  def pages_for_source_url(url)
    scope = Webpage.includes(:jsonld_output).joins(:website).where(url: url)
    if params[:website_id].present?
      scope = scope.where(website_id: params[:website_id])
    else
      scope = scope.where(websites: { test_copy_of_website_id: nil })
    end
    scope.limit(2).to_a
  end
end
