module EntityLinking
  class DecisionsController < ApplicationController
    before_action :load_target

    def show
      LinkEdit.eligible!(@statement, @website)
      @version = LinkEdit.version(@statement)
      @links = JsonUriWrapper.extract_uris_from_cache(@statement.cache).uniq
      @operation = EntityReviewOperation.find_by(id: params[:operation_id], statement_id: @statement.id, kind: %w[add_link remove_link])
    rescue LinkEdit::Conflict => error
      render plain: error.message, status: :conflict
    end

    def create
      operation = LinkEdit.call(website: @website, statement_id: @statement.id, request_key: params[:request_key],
        expected_version: params[:expected_version], action: params[:decision], entity_class: params[:entity_class],
        uri: params[:uri], label: params[:label], edit_reviewed: params[:edit_reviewed] == '1', undo_operation_id: params[:undo_operation_id])
      redirect_to website_entity_decision_path(@website, @statement, operation_id: operation.id), status: :see_other,
        notice: 'Entity decision saved. No refresh, pairing or publication was performed.'
    rescue LinkEdit::Conflict => error
      render plain: error.message, status: :conflict
    rescue ArgumentError, ActiveRecord::RecordNotFound
      render plain: 'Invalid entity decision; reload and review the target Statement.', status: :unprocessable_entity
    end

    private

    def load_target
      @website = Website.find(params[:website_id])
      @statement = Statement.joins(:webpage).where(webpages: { website_id: @website.id }).includes(source: :property, webpage: :website).find(params[:statement_id])
    end
  end
end
