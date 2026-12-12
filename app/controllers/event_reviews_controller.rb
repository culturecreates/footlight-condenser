class EventReviewsController < ApplicationController
  HEALTH_FILTERS = (Health::AffectedPopulation::FILTER_KEYS - [:population_page] + [:health_webpage_id]).freeze
  FILTERS = (%i[property_id cohort term sort direction page per_page odd_only review_filter review_state] + HEALTH_FILTERS).freeze
  before_action :load_website
  before_action :private_response
  rescue_from ActiveRecord::RecordNotFound, with: -> { head :not_found }

  def index
    @filters = review_filters
    health_filters = @filters.slice(*(HEALTH_FILTERS - [:health_webpage_id]).map(&:to_s)).symbolize_keys
    health_page = @website.webpages.event_pages.find(@filters['health_webpage_id']) if @filters['health_webpage_id'].present?
    @query = EventReviews::IndexQuery.new(website: @website, **@filters.except(*HEALTH_FILTERS.map(&:to_s)).symbolize_keys,
      population_filters: health_filters, health_webpage: health_page).call
    @request_key = SecureRandom.uuid
    @latest = EventReviewAssessment.where(website: @website,
      statement_id: @query.rows.flat_map { |row| row[:targets].map(&:id) }).order(:id).to_a.group_by(&:statement_id).transform_values(&:last)
  rescue ArgumentError
    render plain: 'Choose a Property configured for this Website.', status: :bad_request
  end

  def evidence
    @filters = review_filters
    id = Integer(params[:statement_id].to_s, 10)
    statement = @website.webpages.event_pages.joins(:statements).where(statements: { id: id }).first!.statements.find(id)
    @evidence = EventReviews::Evidence.new(statement, website: @website)
    @assessment = EventReviewAssessment.where(website: @website, statement: statement).order(id: :desc).first
    @evidence_token = EventReviews::Assess.token(@evidence)
    respond_to do |format|
      format.html { render :evidence }
      format.json { render json: { html: render_to_string(partial: 'event_reviews/evidence', formats: [:html]),
        statement_id: statement.id, token: @evidence_token } }
    end
  rescue ArgumentError
    head :not_found
  end

  def visual
    @filters = review_filters
    page = @website.webpages.event_pages.find(Integer(params[:webpage_id].to_s, 10))
    pages = @website.webpages.event_pages.where(rdf_uri: Webpages::PublisherUrl.identity_variants(page.rdf_uri)).order(:id)
    unless params[:language_page] == '1'
      page = pages.find_by(language: @website.default_language)
      raise EventReviews::VisualCapture::Unavailable, 'No default-language representation; shared-field visual evidence is unavailable.' unless page
    end
    context = {}
    if params[:input_statement_id].present? || params[:dependency].present?
      context = { statement_id: Integer(params[:input_statement_id].to_s, 10), dependency: Integer(params[:dependency].to_s, 10) }
    end
    @visual = EventReviews::VisualCapture.new(page, **context)
    @visual_evidence = {}
    @tokens = @visual.fields.to_h do |field|
      evidence = EventReviews::Evidence.new(field[:statement], website: @website)
      @visual_evidence[field[:statement].id] = evidence
      shown = evidence.documents.find { |document| document[:webpage_id] == page.id }
      raise EventReviews::Assess::Conflict, 'Capture changed while preparing comparison. Reopen it before assessing.' unless shown && shown[:fingerprint] == @visual.primary_fingerprint
      if @visual.additional_input
        input = evidence.document_chain.entries.find { |entry| entry[:index] == @visual.additional_input[:index] }
        raise EventReviews::Assess::Conflict, 'Additional capture changed; reopen before assessing.' unless input && input[:document] &&
          input.except(:document) == @visual.additional_input.except(:document)
      end
      @capture_signals ||= shown[:signals]
      [field[:statement].id, EventReviews::Assess.token(evidence)]
    end
    assessments = EventReviewAssessment.where(website: @website, statement_id: @tokens.keys).order(:id).to_a.group_by(&:statement_id).transform_values(&:last)
    @primary = EventReviews::PrimaryContent.new(@visual, evidence: @visual_evidence, assessments: assessments)
    @request_key = SecureRandom.uuid
  rescue EventReviews::VisualCapture::Unavailable, EventReviews::Assess::Conflict => error
    render plain: error.message, status: :unprocessable_entity
  rescue ArgumentError
    head :not_found
  end

  def create
    tokens = params.slice(:evidence_tokens).permit(evidence_tokens: {}).fetch(:evidence_tokens, {}).to_h
    receipts = EventReviews::Assess.call(website: @website, statement_ids: params[:statement_ids], tokens: tokens,
      request_key: params[:request_key], verdict: params[:verdict], reviewer: params[:reviewer], note: params[:note],
      reference: params[:reference], capture_assessment: params[:capture_assessment],
      diagnoses: params[:diagnoses], transformation_effect: params[:transformation_effect])
    redirect_to website_event_reviews_path(@website, params.slice(*FILTERS).permit(*FILTERS).to_h),
      status: :see_other, notice: "Saved #{receipts.size} field assessments. Event content, review status, identity and publication were unchanged."
  rescue EventReviews::Assess::Conflict => error
    render plain: error.message, status: :conflict
  rescue ArgumentError, ActiveRecord::RecordInvalid
    render plain: 'Assessment was not saved. Compare each value first; provide a reviewer, explanatory note and valid evidence basis. Positive findings require a successful capture and reference; improvements require a substantive explanation.', status: :unprocessable_entity
  end

  private

  def load_website
    @website = Website.find(params[:website_id])
  end

  def review_filters
    values = params.slice(*FILTERS)
    raise ArgumentError, 'Scalar review filters required' unless values.values.all? { |value| value.is_a?(String) }
    values.permit(*FILTERS).to_h
  end

  # Administrative authentication and CSRF remain inherited. This does not
  # pretend to provide the future named-user/Website-membership boundary.
  def private_response
    response.set_header('Cache-Control', 'no-store')
    response.set_header('Referrer-Policy', 'same-origin')
  end
end
