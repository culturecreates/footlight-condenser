# frozen_string_literal: true

class SourceTestsController < ApplicationController
  before_action :require_local_pilot
  before_action :load_source
  before_action :set_test_referrer_policy
  rescue_from ActiveRecord::RecordNotFound, with: :not_found

  def show
    load_samples
  end

  def create
    load_samples
    @webpage = @sample_scope.find(params[:webpage_id])
    @receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage, expected_fingerprint: params[:document_fingerprint])
    @saved_statement = @source.statements.find_by(webpage_id: @webpage.id)
    render :show
  rescue SourceTests::CachedRun::Unavailable => error
    @test_error = error.message
    render :show, status: :unprocessable_entity
  end

  private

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
