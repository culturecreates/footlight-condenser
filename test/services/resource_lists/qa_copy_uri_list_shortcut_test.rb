# frozen_string_literal: true

require "test_helper"

class ResourceLists::QaCopyUriListShortcutTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  FakeSite = Struct.new(:seedurl, :test_copy_of_website_id, :test_copy_of_website)

  def original
    FakeSite.new("dansedanse-ca", nil, nil)
  end

  def copy
    FakeSite.new("dansedansetest-ca", 42, original)
  end

  test "native QA copy CURIEs are expanded without changing event keys or order" do
    raw = %w[footlight:dansedansetest-ca_z footlight:dansedansetest-ca_a]
    assert_equal [
      "http://kg.footlight.io/resource/dansedansetest-ca_z",
      "http://kg.footlight.io/resource/dansedansetest-ca_a"
    ], ResourceLists::QaCopyUriList.call(website: copy, values: raw)
    assert_equal %w[footlight:dansedansetest-ca_z footlight:dansedansetest-ca_a], raw
  end

  test "existing expanded QA identities stay unchanged" do
    uri = "http://kg.footlight.io/resource/dansedansetest-ca_stable"
    assert_equal [uri], ResourceLists::QaCopyUriList.call(website: copy, values: [uri])
  end

  test "legacy original namespace is still hashed deterministically" do
    key = "footlight:dansedanse-ca_stable"
    assert_equal [Websites::CreateTestCopy.test_uri(key, seedurl: copy.seedurl)],
      ResourceLists::QaCopyUriList.call(website: copy, values: [key])
  end

  test "unknown namespace and blank QA key fail closed" do
    %w[footlight:another-site_z footlight:dansedansetest-ca_].each do |raw|
      assert_raises(ResourceLists::QaCopyUriList::InvalidIdentity) do
        ResourceLists::QaCopyUriList.call(website: copy, values: [raw])
      end
    end
  end
  test "encoded native QA keys retain their original RDF bytes" do
    assert_equal ["http://kg.footlight.io/resource/dansedansetest-ca_chef-d-%C5%93uvre"],
      ResourceLists::QaCopyUriList.call(website: copy, values: ["footlight:dansedansetest-ca_chef-d-%C5%93uvre"])
    assert_raises(ResourceLists::QaCopyUriList::InvalidIdentity) do
      ResourceLists::QaCopyUriList.call(website: copy, values: ["footlight:dansedansetest-ca_bad%zz"])
    end
  end

  test "publisher slugs beginning with hyphen retain their exact QA identity" do
    raw = "footlight:dansedansetest-ca_-rencontre-brel-brassens-et-ferre"
    assert_equal ["http://kg.footlight.io/resource/dansedansetest-ca_-rencontre-brel-brassens-et-ferre"],
      ResourceLists::QaCopyUriList.call(website: copy, values: [raw])
  end

end
