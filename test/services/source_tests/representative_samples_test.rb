require "test_helper"

class SourceTests::RepresentativeSamplesTest < ActiveSupport::TestCase
  setup do
    @source = sources(:one)
    @base = webpages(:one)
    @counter = 0
  end

  def webpage(language: "en", archived: false, website: @source.website)
    @counter += 1
    @base.dup.tap do |page|
      page.assign_attributes(url: "https://example.test/representative-#{@counter}", rdf_uri: "footlight:representative-#{@counter}",
        language: language, website: website, archive_date: archived ? 2.days.ago : 10.days.from_now)
      page.save!
    end
  end

  def statement(cache, status: "ok", manual: false, archived: false, refreshed: Time.current)
    page = webpage(archived: archived)
    stat = Statement.create!(source: @source, webpage: page, status: "initial")
    stat.update_columns(cache: cache, status: status, manual: manual, cache_refreshed: refreshed)
    page
  end

  test "typed saved values are classified without flattening structured data or treating zero as empty" do
    classifier = SourceTests::RepresentativeSamples
    { nil => :empty, "[]" => :empty, '["",null]' => :empty, '0' => :single,
      '"Title"' => :single, "Title" => :single, '[1,2]' => :multiple,
      '["a","b"]' => :multiple, '[["39"],["Regular"]]' => :structured,
      '{"price":39}' => :structured, 'false' => :other }.each do |cache, category|
      assert_equal category, classifier.classify(cache, "ok").first, cache.inspect
    end
    assert_equal :problem, classifier.classify('[]', "problem").first
    assert_equal :missing, classifier.classify('[]', "missing").first
  end

  test "five categories, same source current nonmanual evidence, no acquisition or writes" do
    problem = statement('["old"]', status: "problem")
    missing = statement('[]', status: "missing")
    empty = statement('[]')
    single = statement('["new"]')
    multiple = statement('[1,2]')
    statement('[]', status: "problem", manual: true, refreshed: 1.minute.from_now)
    statement('[]', status: "problem", archived: true, refreshed: 1.minute.from_now)
    SourceTests::CachedRun.expects(:call).never
    Distillator::FetchService.expects(:fetch).never
    before = @source.statements.order(:id).pluck(:id, :cache, :status, :manual, :updated_at)
    assert_no_difference "Statement.count" do
      samples = SourceTests::RepresentativeSamples.call(@source)
      assert_equal %i[problem missing empty single multiple], samples.map(&:category)
      assert_equal [problem, missing, empty, single, multiple].map(&:id), samples.map(&:webpage_id)
    end
    assert_equal before, @source.statements.order(:id).pluck(:id, :cache, :status, :manual, :updated_at)
  end

  test "absent Statement is distinguished from empty and wrong-language or archived pages" do
    absent = webpage
    absent.update_columns(updated_at: 2.minutes.from_now)
    webpage(language: "fr").update_columns(updated_at: 3.minutes.from_now)
    webpage(archived: true).update_columns(updated_at: 4.minutes.from_now)
    webpage(website: websites(:two)).update_columns(updated_at: 5.minutes.from_now)
    manual = statement('[]', manual: true, refreshed: 6.minutes.from_now)
    samples = SourceTests::RepresentativeSamples.call(@source)
    missing = samples.find { |sample| sample.category == :missing }
    assert_equal absent.id, missing.webpage_id
    assert_equal "No saved Statement", missing.label
    assert_not_includes samples.map(&:webpage_id), manual.id
    assert_operator samples.size, :<=, 5
  end
end
