class DatabusController < ApplicationController
  # GET /databus
  # List files on S3
  def index
    @contents = []
    @offset = params[:offset]
    begin
      client = Aws::S3::Client.new(region: "ca-central-1", access_key_id: ENV["ACCESS_KEY_ID"], secret_access_key: ENV["SECRET_ACCESS_KEY"])
      result = client.list_objects(
        bucket: "data.culturecreates.com",
        max_keys: 1000,
        prefix: "databus/culture-creates/footlight/#{cookies[:seedurl]}/"
      )
      @contents = result.contents if result.contents
    rescue Aws::Sigv4::Errors::MissingCredentialsError => e
      flash.now[:notice] = e.message
    end
  end

  # POST /databus?jsonld=&artifact=&version=&file=
  # Save JSON-LD on S3
  def create
    required = [:jsonld, :artifact, :version, :file]
    if required.all? { |k| params.key? k }
      result = ExportGraphToDatabus.save_on_s3(jsonld: params[:jsonld], artifact: params[:artifact], version: params[:version], file:params[:file] )
      redirect_to databus_index_path, notice: "Saving JSON-LD on S3: #{result}"
    else
      render plain: "Missing params. Required: #{required}", status: :bad_request
    end
  rescue Distillator::PublicationPolicy::Denied => error
    render plain: error.message, status: :forbidden
  end

  # POST /databus/artsdata?group=&artifact=&version=&downloadUrl=&downloadFile=&shacl=
  # Create an entry on the Artsdata Databus
  def artsdata
    group = params[:group]
    artifact = params[:artifact]
    download_url = params[:downloadUrl]
    download_file = params[:downloadFile]
    version = params[:version]
    shacl_file = params[:shacl]
    data = ExportGraphToDatabus.add_to_databus(
      group: group,
      artifact: artifact, 
      download_url: download_url, 
      download_file: download_file, 
      version: version, 
      report_callback_url: webhook_messages_url(artifact: artifact, format: :json),
      shacl_file: shacl_file)
    if data.code == 201
      render json: { data: data }.to_json
    else
      render json: { error: data }.to_json
    end
  rescue Distillator::PublicationPolicy::Denied => error
    render json: { error: error.message }, status: :forbidden
  end

end
