require 'test_helper'
class GuidedReviewsControllerTest < ActionDispatch::IntegrationTest
  include EventReviewFixtures
  self.fixture_table_names=[]
  setup { build_review_site }
  test 'Website scoped JSON uses the native read only queue and private response' do
    queue=mock
    queue.expects(:call).returns([])
    GuidedReviews::Queue.expects(:new).with(@site,mode:'future',ids:[],offset:0,review:'quick').returns(queue)
    get website_guided_review_path(@site,format: :json)
    assert_response :success
    assert_equal '[]',response.body
    assert_equal 'no-store',response.headers['Cache-Control']
    assert_equal 'no-referrer',response.headers['Referrer-Policy']
  end
  test 'explicit unreviewed population remains available' do
    queue=mock
    queue.expects(:call).returns([])
    GuidedReviews::Queue.expects(:new).with(@site,mode:'unreviewed',ids:[],offset:0,review:'quick').returns(queue)
    get website_guided_review_path(@site,format: :json,queue:'unreviewed')
    assert_response :success
    assert_equal '[]',response.body
  end
  test 'invalid selections are rejected without extraction' do
    SourceTests::CachedRun.expects(:call).never
    get website_guided_review_path(@site,format: :json,queue:'selected',ids:'not-an-id')
    assert_response :bad_request
  end
end
