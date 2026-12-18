class MessagesController < ApplicationController
  include HarmonizedIndexParams
  PER_PAGE = 100
  skip_before_action :verify_authenticity_token, :authenticate
  # Global delivery history is independent of the remembered editor Website.
  skip_before_action :set_sticky_seedurl, only: :index
  before_action :set_message, only: [:show, :edit, :update, :destroy]

  # GET /messages
  # GET /messages.json
  def index
    options = harmonized_index_params(allowed_filters: [:seedurl], allowed_sorts: ["created_at"],
      default_sort: "created_at", default_direction: "desc", default_per_page: PER_PAGE, max_per_page: PER_PAGE)
    @seedurl = options[:filters][:seedurl].presence
    @seedurl = nil if @seedurl == "all"
    scope = Message.order(created_at: options[:direction], id: options[:direction])
    scope = scope.where(artifact: @seedurl) if @seedurl
    @messages = scope.paginate(page: options[:page], per_page: options[:per_page])
    @pagination_params = { seedurl: @seedurl || "all", per_page: options[:per_page], direction: options[:direction] }

    # Keep the picker focused on ordinary Event sites and genuine delivery
    # ResourceLists (e.g. Gatineau). Do not hide historical raw Messages or
    # invalidate explicit artifact links from diagnostic pages.
    sites = Website.where.not(seedurl: [nil, ""]).order(:name, :id).to_a
    event_sites = sites.select { |site| Distillator::WebsiteIndexGroups.category(site).in?(%i[scheduled unscheduled]) }
    event_ids = Distillator::EventSiteSelection.event_content_ids(event_sites.map(&:id)).to_set
    list_seeds = sites.select { |site| Distillator::WebsiteIndexGroups.category(site) == :resource_lists }.map(&:seedurl)
    delivery_lists = Message.where(artifact: list_seeds).distinct.pluck(:artifact).to_set
    eligible = sites.select { |site| event_ids.include?(site.id) ||
      (Distillator::WebsiteIndexGroups.category(site) == :resource_lists && delivery_lists.include?(site.seedurl)) }
    @site_options = eligible.uniq(&:seedurl).map do |site|
      [site.name.present? ? "#{site.name} (#{site.seedurl})" : site.seedurl, site.seedurl]
    end
    @outside_site_picker = @seedurl.present? && @site_options.none? { |_, seed| seed == @seedurl }
  end

  # GET /messages/1
  # GET /messages/1.json
  def show
  end

  # GET /messages/new
  def new
    @message = Message.new
  end

  # POST /webhook.json
  # Use this for callback URL with Artsdata Databus
  def webhook
    @message = Message.new
    @message.message = params[:message]
    @message.artifact = params[:artifact]
    if params.key?(:publication_token)
      publication = Distillator::Publication.callback_publication(params[:publication_token], params[:artifact])
      return head :forbidden unless publication
      if @message.message.to_s.start_with?("DataID created:")
        return head :unprocessable_entity unless @message.message.delete_prefix("DataID created:").strip == publication.data_id
      end
      @message.publication = publication
    end
    respond_to do |format|
      if @message.save
        format.html { redirect_to @message, notice: 'Message was successfully created.' }
        format.json { render :show, status: :created, location: @message }
      else
        format.html { render :new }
        format.json { render json: @message.errors, status: :unprocessable_entity }
      end
    end
  end

  # GET /messages/1/edit
  def edit
  end

  # POST /messages
  # POST /messages.json
  def create
    @message = Message.new(message_params)

    respond_to do |format|
      if @message.save
        format.html { redirect_to @message, notice: 'Message was successfully created.' }
        format.json { render :show, status: :created, location: @message }
      else
        format.html { render :new }
        format.json { render json: @message.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /messages/1
  # PATCH/PUT /messages/1.json
  def update
    return head :forbidden if @message.publication_id?
    respond_to do |format|
      if @message.update(message_params)
        format.html { redirect_to @message, notice: 'Message was successfully updated.' }
        format.json { render :show, status: :ok, location: @message }
      else
        format.html { render :edit }
        format.json { render json: @message.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /messages/1
  # DELETE /messages/1.json
  def destroy
    return head :forbidden if @message.publication_id?
    @message.destroy
    respond_to do |format|
      format.html { redirect_to messages_url, notice: 'Message was successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_message
      @message = Message.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def message_params
      params.require(:message).permit(:message, :artifact)
    end
end
