# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class SourceTests::DocumentProviderTest < ActiveSupport::TestCase
  setup do
    @source = sources(:one)
    @page = webpages(:one)
    @now = Time.current
    @document = Distillator::CachedDocumentResolver::Document.new(id: 42, body: "<h1>Old</h1>", html: nil,
      successful_refresh: @now - 1.day, scrape_date: @now - 1.day, http_response_code: 200,
      final_url: @page.url, uri_key: "fixture", provenance: { namespace: "shared_read_only" })
    @directory = Pathname.new(Dir.mktmpdir("source-test-documents"))
    SourceTests::DocumentSnapshots.stubs(:directory).returns(@directory)
  end

  teardown do
    FileUtils.remove_entry(@directory) if @directory&.exist?
  end

  test "cached and fresh snapshots are independent and repeated reads never fetch" do
    Distillator::CachedDocumentResolver.expects(:call).with(website: @page.website, url: @page.url,
      wringer: nil, local_only: true).returns(@document)
    Distillator::FetchService.expects(:guarded_internal_fetch).with do |**args|
      args == { url: @page.url, render_js: false, scrape_options: { json_post: false } } &&
        Distillator::Pacing::Context.website.id == @page.website_id
    end.returns(status: :ok, http_code: 200, body: "<h1>New</h1>", final_url: @page.url)
    assert_no_difference ["Distillator::FetchCache.count", "Statement.count", "Webpage.count", "Source.count"] do
      cached = SourceTests::DocumentProvider.call(webpage: @page, source: @source)
      old_token = SourceTests::DocumentSnapshots.store(cached, source: @source, webpage: @page)
      fresh = SourceTests::DocumentProvider.call(webpage: @page, source: @source, mode: "fresh")
      new_token = SourceTests::DocumentSnapshots.store(fresh, source: @source, webpage: @page)
      refute_equal old_token, new_token
      assert_equal @document.fingerprint, SourceTests::DocumentSnapshots.load(old_token, source: @source, webpage: @page).document.fingerprint
      assert_equal "<h1>New</h1>", SourceTests::DocumentSnapshots.load(new_token, source: @source, webpage: @page).document.content
      assert_raises(SourceTests::DocumentSnapshots::Unavailable) do
        SourceTests::DocumentSnapshots.load(old_token, source: @source, webpage: webpages(:two))
      end
      travel 31.minutes do
        assert_raises(SourceTests::DocumentSnapshots::Unavailable) do
          SourceTests::DocumentSnapshots.load(old_token, source: @source, webpage: @page)
        end
      end
    end
  end

  test "failed fresh acquisition never falls back to cached evidence" do
    Distillator::CachedDocumentResolver.expects(:call).never
    Distillator::FetchService.expects(:guarded_internal_fetch).returns(status: :abort, http_code: 503)
    error = assert_raises(SourceTests::DocumentProvider::Unavailable) do
      SourceTests::DocumentProvider.call(webpage: @page, source: @source, mode: "fresh")
    end
    assert_match "HTTP 503", error.message
  end

  test "fresh rendered acquisition refuses before accessing network" do
    Distillator::FetchService.expects(:guarded_internal_fetch).never
    assert_raises(SourceTests::DocumentProvider::Unavailable) do
      SourceTests::DocumentProvider.call(webpage: @page, source: @source, mode: "fresh", render_js: true)
    end
  end
end
