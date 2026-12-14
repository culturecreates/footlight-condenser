require 'test_helper'
class GuidedReviewsAuthenticationBoundaryTest < ActionDispatch::IntegrationTest
  include EventReviewFixtures
  self.fixture_table_names=[]
  setup { build_review_site }
  test 'development still requires explicit configured Basic authentication' do
    Rails.env.stubs(:test?).returns(false)
    Rails.env.stubs(:development?).returns(true)
    Rails.application.credentials.stubs(:basic_authentication).returns({username:'guided-test',password:'fixture-only'})
    get website_guided_review_path(@site,format: :json)
    assert_response :unauthorized
    queue=mock;queue.expects(:call).returns([])
    GuidedReviews::Queue.expects(:new).returns(queue)
    get website_guided_review_path(@site,format: :json),headers:{'HTTP_AUTHORIZATION'=>ActionController::HttpAuthentication::Basic.encode_credentials('guided-test','fixture-only')}
    assert_response :success
  end
  test 'missing development authentication configuration fails closed' do
    Rails.env.stubs(:test?).returns(false)
    Rails.env.stubs(:development?).returns(true)
    Rails.application.credentials.stubs(:basic_authentication).returns(nil)
    get website_guided_review_path(@site,format: :json)
    assert_response :service_unavailable
  end
  test 'native page renders controls without a cached preview or JSON file picker' do
    EventReviews::VisualCapture.expects(:new).never
    get website_guided_review_path(@site)
    assert_response :success
    assert_select '.guided-review'
    assert_select 'iframe', count:0
    assert_select 'input[type=file]', count:0
  end

end
