class GuidedReviewsController < ApplicationController
  before_action :guided_authentication
  def index
    raise ArgumentError unless %i[queue ids offset review].all? { |key| !params.key?(key) || params[key].is_a?(String) }
    @website = Website.find(params[:website_id])
    response.set_header('Cache-Control', 'no-store')
    response.set_header('Referrer-Policy', 'no-referrer')
    respond_to do |format|
      format.html
      format.json do
        ids = params.fetch(:ids, '').split(',').map { |id| Integer(id, 10) }
        render json: GuidedReviews::Queue.new(@website, mode: params.fetch(:queue, GuidedReviews::Queue::DEFAULT_MODE), ids: ids, offset: params.fetch(:offset, 0), review: params.fetch(:review, 'quick')).call
      end
    end
  rescue ArgumentError
    render plain: 'Invalid review queue or selection.', status: :bad_request
  end

  private
  def guided_authentication
    return if Rails.env.test?
    credentials = Rails.application.credentials.basic_authentication
    return render plain: 'Configure application authentication before Guided Review.', status: :service_unavailable unless credentials
    authenticate_or_request_with_http_basic { |user, password| user == credentials[:username] && password == credentials[:password] }
  end
end
