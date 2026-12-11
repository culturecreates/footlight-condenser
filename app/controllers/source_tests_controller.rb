# frozen_string_literal: true

class SourceTestsController < ApplicationController
  before_action :require_local_pilot
  before_action :load_source
  before_action :set_test_referrer_policy
  rescue_from ActiveRecord::RecordNotFound, with: :not_found

  def show
    load_samples
    @algorithm = @source.algorithm_value.to_s
  end

  def create
    load_samples
    @algorithm = @source.algorithm_value.to_s
    if params.key?(:draft_algorithm)
      draft = params[:draft_algorithm]
      unless draft.is_a?(String) && draft.bytesize <= SourceTests::CachedRun::MAX_ALGORITHM_BYTES
        raise SourceTests::CachedRun::Unavailable, "Draft DSL must be text of at most #{SourceTests::CachedRun::MAX_ALGORITHM_BYTES} bytes; original editor is unchanged"
      end
      @algorithm = draft
    end
    return render :show if params[:prepare_draft] == "1"
    @webpage = @sample_scope.find(params[:webpage_id])
    mode = params[:document_mode].presence || "cached"
    @cached_snapshot_token = params[:cached_snapshot_token].presence
    @fresh_snapshot_token = params[:fresh_snapshot_token].presence
    @active_snapshot_token = params[:snapshot_token].presence
    @active_document_fingerprint = params[:document_fingerprint].presence
    token = case mode
    when "repeat" then params[:snapshot_token].presence
    when "repeat_cached" then @cached_snapshot_token
    when "repeat_fresh" then @fresh_snapshot_token
    end
    raise SourceTests::CachedRun::Unavailable, "No retained diagnostic snapshot" if mode.start_with?("repeat") && token.blank?
    @receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage,
      expected_fingerprint: (params[:document_fingerprint] if mode == "repeat"),
      document_mode: mode, snapshot_token: token, retain_document: true,
      draft_algorithm: (params.key?(:draft_algorithm) ? @algorithm : nil))
    @active_snapshot_token = @receipt["snapshot_token"]
    @active_document_fingerprint = @receipt["document_fingerprint"]
    if @receipt["document_mode"] == "cached"
      @cached_snapshot_token = @receipt["snapshot_token"]
    elsif @receipt["document_mode"] == "fresh"
      @fresh_snapshot_token = @receipt["snapshot_token"]
    end
    @saved_statement = @source.statements.find_by(webpage_id: @webpage.id)
    render_test_result
  rescue SourceTests::CachedRun::Unavailable => error
    @test_error = error.message
    @failure_kind = case error
    when SourceTests::CachedRun::SnapshotUnavailable then "snapshot"
    when SourceTests::CachedRun::AcquisitionUnavailable then "acquisition"
    else "diagnostic"
    end
    if @failure_kind == "snapshot" && params[:document_mode] == "repeat"
      @active_snapshot_token = @active_document_fingerprint = nil
    end
    render_test_result(status: :unprocessable_entity)
  end

  private

  def render_test_result(status: :ok)
    if params[:comparison] == "1"
      render json: { receipt: @receipt, error: @test_error, failure_kind: @failure_kind, cached_token: @cached_snapshot_token, fresh_token: @fresh_snapshot_token }, status: status
    elsif params[:inline] == "1"
      render partial: "source_tests/inline_result", status: status
    else
      render :show, status: status
    end
  end

  # Do not expose the fork-based trusted-Ruby pilot in staging/production.
  # Keep ApplicationController's authentication and CSRF protection intact.
  def require_local_pilot
    head :not_found unless Rails.env.test? || (Rails.env.development? && request.local?)
  end

  # Rails rejects a null Origin on POST (including valid CSRF tokens).
  # Preserve both token and origin verification; allow only same-origin referrers
  # from this local workspace, never disclose its URL to other sites.
  def set_test_referrer_policy
    response.set_header("Referrer-Policy", "same-origin")
    response.set_header("Cache-Control", "no-store")
  end

  def not_found
    head :not_found
  end

  def load_source
    @source = Source.find(params[:source_id])
  end

  def load_samples
    @sample_scope = SourceTests::CachedRun.sample_scope(@source)
    @samples = @sample_scope.order(updated_at: :desc, id: :desc).limit(25).to_a
    if params[:webpage_id].present?
      @webpage = @sample_scope.find(params[:webpage_id])
      @samples.unshift(@webpage) unless @samples.any? { |page| page.id == @webpage.id }
    else
      # Prefer a real Statement for this Source over an unrelated recent page.
      @webpage = @sample_scope.where(id: @source.statements.select(:webpage_id)).order(updated_at: :desc, id: :desc).first || @samples.first
      @samples.unshift(@webpage) if @webpage && @samples.none? { |page| page.id == @webpage.id }
    end
  end
end
