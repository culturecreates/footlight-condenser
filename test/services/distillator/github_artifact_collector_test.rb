# frozen_string_literal: true

require "test_helper"
require "zip"

class Distillator::GithubArtifactCollectorTest < ActiveSupport::TestCase
  include WebMock::API
  self.fixture_table_names = []
  COLLECTOR = Distillator::GithubArtifactCollector
  API = "https://api.github.com/repos/example/maskinonge/actions/artifacts/55/zip"
  STORE = "https://example.blob.core.windows.net/artifacts/file.zip?signature=test"

  setup do
    WebMock.reset!
    @collector = COLLECTOR.new(repository: "example/maskinonge", token: "test-token")
    @bytes = archive([["result.json", "{}"], ["events.ttl", "example"]])
  end

  teardown do
    WebMock.reset!
  end

  def archive(entries)
    Zip::OutputStream.write_buffer do |zip|
      entries.each do |name, body|
        zip.put_next_entry(name)
        zip.write(body)
      end
    end.string
  end

  def artifact(bytes = @bytes)
    { id: 55, size_in_bytes: bytes.bytesize, digest: "sha256:#{Digest::SHA256.hexdigest(bytes)}" }
  end

  def stub_redirect(location = STORE)
    stub_request(:get, API).with(headers: { "Authorization" => "Bearer test-token" })
      .to_return(status: 302, headers: { "Location" => location })
  end

  def stub_storage(bytes = @bytes)
    stub_request(:get, STORE).with { |request| !request.headers.key?("Authorization") }
      .to_return(status: 200, body: bytes)
  end

  test "authenticated redirect and digest yield in-memory files without forwarding token" do
    stub_redirect
    stub_storage
    assert_equal({ "result.json" => "{}", "events.ttl" => "example" }, @collector.call(artifact))
  end

  test "untrusted redirects are rejected before any storage request" do
    ["http://example.blob.core.windows.net/file", "https://example.org/file",
     "https://example.blob.core.windows.net.example.org/file", "https://user@example.blob.core.windows.net/file"].each do |location|
      stub_redirect(location)
      assert_raises(COLLECTOR::Error) { @collector.call(artifact) }
    end
  end

  test "missing digest and altered archives are rejected" do
    assert_raises(COLLECTOR::Error) { @collector.call(artifact.merge(digest: nil)) }
    stub_redirect
    stub_storage("changed")
    assert_raises(COLLECTOR::Error) { @collector.call(artifact) }
  end

  test "unsafe paths and missing manifest are rejected" do
    stub_redirect
    [archive([["../result.json", "{}"]]), archive([["events.ttl", "example"]])].each do |bytes|
      stub_storage(bytes)
      assert_raises(COLLECTOR::Error) { @collector.call(artifact(bytes)) }
    end
  end

  test "duplicate archive entries cannot hide conflicting evidence" do
    stub_redirect
    # rubyzip may collapse duplicate names when writing. Create two distinct
    # equal-length names, then patch both local and central directory headers.
    bytes = archive([["result.json", "{}"], ["second.json", "{\"other\":true}"]])
    assert_equal 2, bytes.scan("second.json").size
    bytes = bytes.gsub("second.json", "result.json")
    assert_equal 4, bytes.scan("result.json").size
    stub_storage(bytes)
    assert_raises(COLLECTOR::Error) { @collector.call(artifact(bytes)) }
  end

  test "bounds decompressed bytes independently of compressed bytes" do
    stub_redirect
    bytes = archive([["result.json", "x" * 1025]])
    stub_storage(bytes)
    original = COLLECTOR::MAX_BYTES
    begin
      COLLECTOR.send(:remove_const, :MAX_BYTES)
      COLLECTOR.const_set(:MAX_BYTES, 1024)
      assert_raises(COLLECTOR::Error) { @collector.call(artifact(bytes)) }
    ensure
      COLLECTOR.send(:remove_const, :MAX_BYTES)
      COLLECTOR.const_set(:MAX_BYTES, original)
    end
  end
end
