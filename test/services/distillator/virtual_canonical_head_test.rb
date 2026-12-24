# frozen_string_literal: true

require "test_helper"

class VirtualCanonicalHeadTest < ActiveSupport::TestCase
  include WebMock::API
  self.fixture_table_names = []
  Head = Distillator::VirtualCanonicalHead
  Collection = Struct.new(:source_url, :canonical_head_template, :canonical_path_prefix, :website)

  setup do
    WebMock.reset!
    @collection = Collection.new("https://example.org/calendar.json", "https://example.org/?p={id}", "/events/", nil)
    Distillator::FetchGuard.stubs(:check_url).returns(stub(allowed?: true))
    Distillator::Pacing::Controller.stubs(:admit).returns(nil)
  end

  teardown do
    WebMock.reset!
  end

  test "one HEAD reads a relative Location without following it" do
    request = stub_request(:head, "https://example.org/?p=7").to_return(status: 301, headers: { "Location" => "/events/the-show/" })
    assert_equal "https://example.org/events/the-show/", Head.resolve!(@collection, "7")
    assert_requested request, times: 1
    assert_not_requested :head, "https://example.org/events/the-show/"
    assert_not_requested :get, "https://example.org/events/the-show/"
  end

  test "unsafe or ambiguous responses cannot mint an identity" do
    ["https://other.example/events/show", "/events/", "/events/a/b", "/events/show?next=1", "/events/%2e%2e", "/other/show"].each do |location|
      stub_request(:head, "https://example.org/?p=7").to_return(status: 302, headers: { "Location" => location })
      assert_raises(Head::Invalid) { Head.resolve!(@collection, "7") }
    end
    stub_request(:head, "https://example.org/?p=7").to_return(status: 200)
    assert_raises(Head::Invalid) { Head.resolve!(@collection, "7") }
    stub_request(:head, "https://example.org/?p=7").to_return(status: 403)
    assert_raises(Head::Invalid) { Head.resolve!(@collection, "7") }
  end

  test "a different origin is rejected before network admission" do
    @collection.canonical_head_template = "https://other.example/?p={id}"
    Distillator::FetchGuard.expects(:check_url).never
    assert_raises(Head::Invalid) { Head.resolve!(@collection, "7") }
  end
end
