class HealthPortfolioReportsController < ApplicationController
  def index
    @cohort = params[:cohort].presence || "client_sites"
    return head :bad_request unless HealthPortfolioReport.valid_cohort?(@cohort)
    load_reports
  end

  def create
    @cohort = params[:cohort]
    return render plain: "Invalid report cohort", status: :bad_request unless HealthPortfolioReport.valid_cohort?(@cohort)

    report = HealthPortfolioReport.request!(cohort: @cohort)
    report.dispatch!
    redirect_to health_portfolio_report_path(report), status: :see_other
  rescue ArgumentError => error
    @request_error = error.message
    load_reports
    render :index, status: :unprocessable_entity
  end

  def show
    @report = HealthPortfolioReport.find(params[:id])
    # Polling must never read full diagnostic payloads.
    @items = @report.items.select(:id, :website_id, :website_name, :client, :business_importance, :status, :started_at, :completed_at, :error_code, :summary)
      .order(client: :desc, website_name: :asc, id: :asc).to_a
    @previous = HealthPortfolioReport.where(cohort: @report.cohort, status: %w[completed completed_with_issues])
      .where("id < ?", @report.id).order(id: :desc).pick(:id)
    response.headers["Cache-Control"] = "no-store"
    respond_to do |format|
      format.html
      format.json { render json: { html: render_to_string(partial: "status", formats: [:html]), finished: @report.terminal? } }
    end
  end

  def update
    report = HealthPortfolioReport.find(params[:id])
    report.dispatch!
    redirect_to health_portfolio_report_path(report), status: :see_other
  end

  def evidence
    report = HealthPortfolioReport.find(params[:id])
    item = report.items.find(params[:item_id])
    return head :conflict unless item.status == "completed"
    response.headers["Cache-Control"] = "no-store"
    send_data JSON.pretty_generate(item.result), filename: "health-portfolio-#{report.id}-website-#{item.website_id}.json",
      type: "application/json; charset=utf-8", disposition: "attachment"
  end

  private

  def load_reports
    @reports = HealthPortfolioReport.where(cohort: @cohort).order(id: :desc).limit(25)
  end
end
