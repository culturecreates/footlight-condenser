class HealthController < ApplicationController
  before_action :set_scope

  def show
    if params.key?(:population)
      return head :bad_request unless request.format.html?

      filters = Health::AffectedPopulation::FILTER_KEYS.index_with { |key| params[key] }
      return head :bad_request unless Health::AffectedPopulation.valid_filters?(filters, webpage: @health_webpage)

      @population = Health::AffectedPopulation.call(website: @health_website, webpage: @health_webpage, filters: filters)
      return render :population
    end
    @health_tab = !@health_webpage && %w[artsdata journal].include?(params[:tab]) ? params[:tab] : "condenser"
    # The HTML Journal needs only retained receipts and current schedule
    # settings. Keep full assessment/diagnostic JSON compatibility.
    journal_only = @health_tab == "journal" && request.format.html?
    unless journal_only
      @assessment = Health::Assessment.routine(website: @health_website, webpage: @health_webpage)
      @initial_baseline = HealthBaseline.find_by(website_id: @health_website.id) unless @health_webpage
    end
    @schedule_observation = @assessment&.dig(:schedule_observation) || Health::ScheduleObservation.call(website: @health_website) unless @health_webpage
    if @health_tab == "condenser" || !request.format.html?
      load_diagnostics
    end
    if @health_tab == "journal"
      filters = Health::JournalFilters::KEYS.index_with { |key| params[key] }
      if request.format.html? && params[:journal_view] != "receipts"
        @delivery_intervals = Health::DeliveryIntervals.call(website: @health_website,
          selected: params[:delivery_interval], before: params[:interval_before])
        if @delivery_intervals[:errors].empty?
          @operation_journal = Health::OperationJournal.call(website: @health_website, filters: filters, window: @delivery_intervals[:window])
        end
      else
        @operation_journal = Health::OperationJournal.call(website: @health_website, filters: filters)
      end
      if params[:compare_discovery].present?
        @discovery_comparison = Health::DiscoveryComparison.call(website: @health_website, run_id: params[:compare_discovery])
      end
    end
    if @health_tab == "artsdata" && request.format.html?
      @artsdata_evidence = Health::ArtsdataExportEvidence.call(website: @health_website, assessment: @assessment)
      raw_days = params[:days].presence || "30"
      return head :bad_request unless %w[7 30 90].include?(raw_days)
      @artsdata_cohort = params[:cohort].presence
      return head :bad_request if @artsdata_cohort && (!@artsdata_cohort.is_a?(String) ||
        (@artsdata_cohort != "all" && !Distillator::Cohorts::Registry.keys.include?(@artsdata_cohort)))
      @artsdata_accounting = Health::ArtsdataAccounting.call(websites: [@health_website], days: raw_days.to_i)
    end
    @type_inventory = Health::TypeInventory.call(website: @health_website, assessment: @assessment,
      selected: params[:type]) if @health_tab == "condenser" && !@health_webpage && request.format.html?
    respond_to do |format|
      format.html
      format.json { render json: { assessment: @assessment, latest_diagnostic: receipt(@latest_diagnostic),
        last_completed_diagnostic: receipt(@last_completed_diagnostic), selected_diagnostic: receipt(@selected_diagnostic),
        initial_baseline: baseline_receipt, operation_journal: @operation_journal, discovery_comparison: @discovery_comparison } }
    end
  end

  def create
    run = Health::DiagnosticRequest.call(website: @health_website, webpage: @health_webpage)
    message = run.status == "running" ? "Diagnostic already running; no duplicate assessment was started." : "Saved-evidence diagnostic queued. No source fetch, refresh, repair or publication was requested."
    redirect_to health_location(run_id: run.id), status: :see_other, notice: message
  rescue StandardError => error
    Rails.logger.warn(event: "health.enqueue_failed", website_id: @health_website.id, error_class: error.class.name)
    redirect_to health_location, status: :see_other, alert: "Diagnostic could not be queued. Existing evidence and operational data are unchanged."
  end

  private

  def load_diagnostics
    runs = HealthDiagnosticRun.for_scope(@health_website, @health_webpage)
    @latest_diagnostic = runs.order(id: :desc).first
    @last_completed_diagnostic = runs.where(status: "completed").order(id: :desc).first
    @selected_diagnostic = params[:run_id].present? ? runs.find(params[:run_id]) : @last_completed_diagnostic
    @diagnostic_comparable = @selected_diagnostic&.configuration_digest == @assessment[:configuration_digest]
  end

  def set_scope
    if params[:webpage_id]
      @health_webpage = Webpage.find(params[:webpage_id])
      raise ActiveRecord::RecordNotFound unless @health_webpage.rdfs_class.name == "Event"
      @health_website = @health_webpage.website
    else
      @health_website = Website.find(params[:website_id])
    end
  end

  def health_location(**options)
    @health_webpage ? webpage_health_path(@health_webpage, **options) : website_health_path(@health_website, **options)
  end

  def baseline_receipt
    return unless @initial_baseline
    @initial_baseline.as_json(only: %i[id website_id captured_at completed_at configuration_digest payload_version payload])
  end

  def receipt(run)
    return unless run
    { id: run.id, status: run.status, queued_at: run.created_at, started_at: run.started_at,
      completed_at: run.completed_at, error_code: run.error_code,
      configuration_comparable: run.configuration_digest == @assessment[:configuration_digest], result: run.result }
  end
end
