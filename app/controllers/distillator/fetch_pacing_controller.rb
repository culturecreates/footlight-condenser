module Distillator
  class FetchPacingController < ApplicationController
    def index
      @host_query = params[:host].to_s.strip.first(255)
      @profiles = FetchHostProfile.order(:host)
      @profiles = @profiles.where("host ILIKE ?", "%#{FetchHostProfile.sanitize_sql_like(@host_query)}%") if @host_query.present?
      @profiles = @profiles.limit(200).includes(sites: :website)
      @jobs = FetchDeferredJob.where(status: %w[waiting suspended]).order(updated_at: :desc).limit(100)
      @cycles = RefreshCycle.includes(:website).order(id: :desc).limit(50)
      @tasks = RefreshTask.where(cycle_id: @cycles.map(&:id)).where.not(status: "succeeded").order(:id).limit(100)
    end

    def update
      profile = FetchHostProfile.find(params[:id])
      profile.update!(params.require(:profile).permit(:mode, :min_delay_ms, :max_delay_ms))
      redirect_to distillator_fetch_pacing_index_path, notice: "Host policy saved. Existing cooldowns and suspensions remain in force."
    rescue ActiveRecord::RecordInvalid => error
      redirect_to distillator_fetch_pacing_index_path, alert: error.record.errors.full_messages.to_sentence
    end

    def resume
      FetchHostProfile.find(params[:id]).resume_after_review!
      redirect_to distillator_fetch_pacing_index_path, notice: "Suspension reviewed. Server cooldowns remain in force; restart suspended jobs separately."
    rescue ArgumentError => error
      redirect_to distillator_fetch_pacing_index_path, alert: error.message
    end

    def restart_job
      FetchDeferredJob.find(params[:job_id]).restart!
      redirect_to distillator_fetch_pacing_index_path, notice: "Job restarted with its original arguments and a new continuation. Host admission still applies."
    rescue ArgumentError => error
      redirect_to distillator_fetch_pacing_index_path, alert: error.message
    end

    def retry_task
      RefreshTask.find(params[:task_id]).retry_after_review!
      redirect_to distillator_fetch_pacing_index_path, notice: "Refresh task requeued."
    rescue ArgumentError => error
      redirect_to distillator_fetch_pacing_index_path, alert: error.message
    end

    def retry_roots
      RefreshCycle.find(params[:cycle_id]).queue_roots!
      redirect_to distillator_fetch_pacing_index_path, notice: "Root refresh work queued. Review any outstanding tasks below."
    rescue ArgumentError => error
      redirect_to distillator_fetch_pacing_index_path, alert: error.message
    end
  end
end
