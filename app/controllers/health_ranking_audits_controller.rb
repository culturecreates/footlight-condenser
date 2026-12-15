class HealthRankingAuditsController < ApplicationController
  def index
    @audits = HealthRankingAudit.order(id: :desc).limit(30)
  end

  def show
    @audit = HealthRankingAudit.find(params[:id])
    response.headers["Cache-Control"] = "no-store"
    respond_to do |format|
      format.html
      format.json { render json: @audit }
    end
  end

  def create
    job = HealthRankingAuditJob.perform_later
    return head :service_unavailable unless job
    redirect_to health_ranking_audits_path, status: :see_other, notice: "Ranking audit queued; reload history after the worker completes."
  end
end
