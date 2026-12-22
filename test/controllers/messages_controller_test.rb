require 'test_helper'

class MessagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @message = messages(:one)
  end

  test "should get index" do
    get messages_url
    assert_response :success
  end

  test "should get new" do
    get new_message_url
    assert_response :success
  end

  test "should create message" do
    assert_difference('Message.count') do
      post messages_url, params: { message: { artifact: @message.artifact, message: @message.message } }
    end

    assert_redirected_to message_url(Message.last)
  end

  test "should show message" do
    get message_url(@message)
    assert_response :success
  end

  test "should get edit" do
    get edit_message_url(@message)
    assert_response :success
  end

  test "should update message" do
    patch message_url(@message), params: { message: { artifact: @message.artifact, message: @message.message } }
    assert_redirected_to message_url(@message)
  end

  test "should destroy message" do
    assert_difference('Message.count', -1) do
      delete message_url(@message)
    end

    assert_redirected_to messages_url
  end

  test "signed publication callback associates only the matching dataset and cannot be edited" do
    site = websites(:one)
    publication = Distillator::Publication.create!(website: site, artifact: site.seedurl, version: "v1",
      dataset_uri: "http://kg.artsdata.ca/databus/culture-creates/footlight/#{site.seedurl}/v1#Dataset",
      download_url: "https://example.org/v1.json", sha256: "a" * 64, byte_size: 2, eligible_event_count: 0,
      conversion_exclusion_count: 0, emitted_event_node_count: 0, submission_attempted_at: Time.current)
    token = publication.signed_id(purpose: Distillator::Publication::CALLBACK_PURPOSE)
    params = { artifact: site.seedurl, publication_token: token, message: "Artsdata import result: {:code=>204}" }
    assert_difference("Message.count", 1) do
      post webhook_messages_url(format: :json), params: params
      assert_response :created
    end
    message = publication.messages.sole
    assert_equal params[:message], message.message
    assert_no_difference("Message.count") do
      post webhook_messages_url(format: :json), params: params.merge(artifact: websites(:two).seedurl)
      assert_response :forbidden
      post webhook_messages_url(format: :json), params: params.merge(publication_token: "invalid")
      assert_response :forbidden
      post webhook_messages_url(format: :json), params: params.merge(message: "DataID created: other")
      assert_response :unprocessable_entity
    end
    patch message_url(message), params: { message: { message: "changed" } }
    assert_response :forbidden
    delete message_url(message)
    assert_response :forbidden
    assert_equal params[:message], message.reload.message

    # Legacy callers continue to work but cannot manufacture version evidence.
    post webhook_messages_url(format: :json), params: params.except(:publication_token)
    assert_response :created
    assert_nil Message.order(:id).last.publication_id
  end

  test "site filtered messages paginate at 100 with stable ordering and preserve the site" do
    site = websites(:two)
    Message.insert_all!(103.times.map { |i| { artifact: site.seedurl, message: "Paged message #{i}", created_at: Time.current, updated_at: Time.current } })
    expected = Message.where(artifact: site.seedurl).order(created_at: :desc, id: :desc).pluck(:id)
    Distillator::FetchService.expects(:fetch).never
    Distillator::TransitionCheckJob.expects(:perform_later).never

    get messages_url, params: { seedurl: site.seedurl }
    assert_response :success
    assert_select 'table.messages-table tbody tr', count: 100
    first_ids = response.parsed_body.css('table.messages-table a').select { |link| link.text == "Show" }.map { |link| link['href'].split('/').last.to_i }
    assert_equal expected.first(100), first_ids
    assert_select "a[rel=next][href*='seedurl=#{site.seedurl}'][href*='page=2']"

    get messages_url, params: { seedurl: site.seedurl, page: 2 }
    assert_response :success
    assert_select 'table.messages-table tbody tr', count: expected.drop(100).length
    second_ids = response.parsed_body.css('table.messages-table a').select { |link| link.text == "Show" }.map { |link| link['href'].split('/').last.to_i }
    assert_equal expected.drop(100), second_ids
    assert_empty first_ids & second_ids
  end

  test "site filter matches the artifact exactly and retains history for removed sites" do
    Message.create!(artifact: "removed-site", message: "Old export report")
    Message.create!(artifact: "removed-site-other", message: "Different site's report")
    get messages_url, params: { seedurl: "removed-site", page: 1 }
    assert_response :success
    assert_select "select[name=seedurl] option[value='removed-site'][selected]"
    assert_select 'table.messages-table tbody tr', count: 1
    assert_includes response.body, "Old export report"
    assert_not_includes response.body, "Different site&#39;s report"
    assert_select 'form[action="/messages"] input[name=page]', count: 0
    assert_select 'a[href="/messages?seedurl=all"]', text: "Clear filter"
  end

  test "global and blank filters ignore sticky Website without changing it" do
    site = websites(:one)
    other = websites(:two)
    Message.create!(artifact: site.seedurl, message: "Remembered site callback")
    Message.create!(artifact: other.seedurl, message: "Other site callback")
    cookies[:seedurl] = site.seedurl
    [nil, "", "all"].each do |selection|
      get messages_url, params: { seedurl: selection }.compact
      assert_response :success
      assert_select "select[name=seedurl] option[value=all][selected]"
      assert_includes response.body, "Remembered site callback"
      assert_includes response.body, "Other site callback"
      assert_equal site.seedurl, cookies[:seedurl]
      assert_select "a[href*='seedurl=all'][href*='direction=asc']"
    end
    get messages_url(format: :json), params: { seedurl: "all" }
    assert_response :success
    assert_includes response.parsed_body.map { |row| row["artifact"] }, other.seedurl
  end

  test "site picker excludes special and non Event sites but keeps actual ResourceList delivery" do
    event_site = websites(:one)
    template = Website.create!(name: "Example Template", seedurl: "messages-template", graph_name: "http://example.org/graph", default_language: "en")
    test_site = websites(:musiconmain)
    entity = Website.create!(name: "Example Places", seedurl: "messages-places", graph_name: "http://example.org/graph", default_language: "en")
    non_event = Website.create!(name: "Non Event example", seedurl: "messages-non-event", graph_name: "http://example.org/graph", default_language: "en")
    delivery = Website.create!(name: "Example Resource List", seedurl: "messages-RList", graph_name: "http://example.org/graph", default_language: "en")
    no_delivery = Website.create!(name: "Other Resource List", seedurl: "other-messages-RList", graph_name: "http://example.org/graph", default_language: "en")
    [template, test_site, entity, non_event, delivery].each do |site|
      Message.create!(artifact: site.seedurl, message: "Callback for #{site.seedurl}")
    end
    get messages_url
    assert_response :success
    values = response.parsed_body.css("select[name=seedurl] option").map { |option| option["value"] }
    assert_includes values, event_site.seedurl
    assert_includes values, delivery.seedurl
    [template, test_site, entity, non_event, no_delivery].each { |site| refute_includes values, site.seedurl }
    assert_includes response.body, "Callback for #{template.seedurl}"
    get messages_url, params: { seedurl: template.seedurl }
    assert_response :success
    assert_select "select[name=seedurl] option[value='#{template.seedurl}'][selected]"
    assert_includes response.body, "Outside the regular Event/delivery site list"
    assert_select "table.messages-table tbody tr", count: 1
  end

  test "global list and JSON are paginated and invalid paging cannot load the whole table" do
    Message.insert_all!(105.times.map { |i| { artifact: "global-pages", message: "Global #{i}", created_at: Time.current, updated_at: Time.current } })
    get messages_url, params: { page: "bad", per_page: 100000 }
    assert_response :success
    assert_select 'table.messages-table tbody tr', count: 100
    get messages_url(format: :json), params: { seedurl: "global-pages", page: 2 }
    assert_response :success
    assert_equal 5, response.parsed_body.length
    assert response.parsed_body.all? { |message| message['artifact'] == "global-pages" }
  end
end
