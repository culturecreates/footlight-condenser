require "test_helper"
require "timeout"

class Distillator::FetchCacheWriteRaceTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  self.use_transactional_tests = false
  URL = "https://example.org/cache-write-race-regression"
  KEY = Distillator::WringerUrlKey.call(URL).uri_key
  Client = Struct.new(:handler) do
    def fetch(url:) = handler.call(url)
  end
  setup { Distillator::FetchCache.where(uri_key: KEY).delete_all }
  teardown { Distillator::FetchCache.where(uri_key: KEY).delete_all }

  def response(code = 200)
    { status: code == 200 ? :ok : :abort, body: "<html><title>Accepted</title>Last good</html>",
      raw_body: code == 200 ? "<html><title>Accepted</title>Last good</html>" : "Unavailable", http_code: code,
      headers: {}, final_url: URL, redirect_chain: [], fetch_path: "legacy", wringer: {} }
  end

  test "concurrent cache misses retry the unique-index collision without refetching" do
    arrived, release = Queue.new, Queue.new
    calls = Queue.new
    barrier = ->(record) do
      if record.uri_key == KEY && !Thread.current[:cache_race_waited]
        Thread.current[:cache_race_waited] = true
        arrived << true
        Timeout.timeout(10) { release.pop }
      end
    end
    Distillator::FetchCache.set_callback(:create, :before, barrier)
    workers = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          client = Client.new(->(_url) { calls << true; response })
          Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: client)
        end
      end
    end
    Timeout.timeout(10) { 2.times { arrived.pop } }
    2.times { release << true }
    results = workers.map(&:value)
    assert_equal 2, calls.size
    assert results.all? { |result| result.status == :ok && result.html.include?("Last good") }
    assert_equal 1, Distillator::FetchCache.where(uri_key: KEY).count
    assert_equal 1, results.map { |result| result.cache.id }.uniq.size
  ensure
    2.times { release << true } if release
    workers&.each { |worker| worker.join(15) }
    Distillator::FetchCache.skip_callback(:create, :before, barrier) if barrier
  end

  test "a nested successful write is retained when the outer attempt fails" do
    nested = Client.new(->(_url) { response })
    outer = Client.new(->(_url) do
      Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: nested)
      response(503)
    end)
    result = Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: outer)
    assert_equal 503, result.http_response_code
    assert_includes result.html, "Last good"
    assert result.successful_refresh
    assert_includes result.hints, "last_good_preserved_failure"
    assert_equal 1, Distillator::FetchCache.where(uri_key: KEY).count
    client = Client.new(->(*) { raise "A fresh cache retry must not fetch" })
    assert Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: client).cache_hit
  end

  test "a validation-time uniqueness collision also retries against the committed winner" do
    arrived, duplicate = Queue.new, Queue.new
    release = { winner: Queue.new, loser: Queue.new }
    before = ->(record) do
      if record.uri_key == KEY && !Thread.current[:validation_race_waited]
        Thread.current[:validation_race_waited] = true
        role = Thread.current[:validation_race_role]
        arrived << role
        Timeout.timeout(10) { release.fetch(role).pop }
      end
    end
    after = ->(record) do
      duplicate << true if record.uri_key == KEY && record.errors.details[:uri_key].any? { |item| item[:error] == :taken }
    end
    Distillator::FetchCache.set_callback(:validation, :before, before)
    Distillator::FetchCache.set_callback(:validation, :after, after)
    workers = %i[winner loser].to_h do |role|
      [role, Thread.new do
        Thread.current[:validation_race_role] = role
        ActiveRecord::Base.connection_pool.with_connection do
          Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: Client.new(->(*) { response }))
        end
      end]
    end
    Timeout.timeout(10) { 2.times { arrived.pop } }
    release[:winner] << true
    winner = workers[:winner].value
    release[:loser] << true
    loser = workers[:loser].value
    assert_equal 1, duplicate.size
    assert_equal winner.cache.id, loser.cache.id
    assert_equal 1, Distillator::FetchCache.where(uri_key: KEY).count
  ensure
    release&.each_value { |queue| queue << true }
    workers&.each_value { |worker| worker.join(15) }
    Distillator::FetchCache.skip_callback(:validation, :before, before) if before
    Distillator::FetchCache.skip_callback(:validation, :after, after) if after
  end

  test "a concurrent different body profile remains stored but is not served after a failed request" do
    outer = Client.new(->(_url) do
      Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, render_js: true, client: Client.new(->(*) { response }))
      response(503)
    end)
    result = Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: outer)
    assert_nil result.html
    assert_includes result.cache.html, "Last good"
    assert_equal true, result.cache.signals.dig("body_profile", "render_js")
  end

  test "non-uniqueness validation errors propagate without retrying or disabling validation" do
    calls = 0
    reject = ->(record) { record.errors.add(:normalized_url, :invalid) if record.uri_key == KEY }
    Distillator::FetchCache.set_callback(:validation, :before, reject)
    client = Client.new(->(*) { calls += 1; response })
    error = assert_raises(ActiveRecord::RecordInvalid) { Distillator::FetchCacheStore.fetch(uri: URL, mode: :legacy, client: client) }
    assert error.record.errors.added?(:normalized_url, :invalid)
    assert_equal 1, calls
    assert_empty Distillator::FetchCache.where(uri_key: KEY)
  ensure
    Distillator::FetchCache.skip_callback(:validation, :before, reject) if reject
  end

  test "the model and database both continue enforcing URI-key uniqueness" do
    Distillator::FetchCache.create!(uri_key: KEY, normalized_url: URL)
    assert_raises(ActiveRecord::RecordInvalid) { Distillator::FetchCache.create!(uri_key: KEY) }
    assert_raises(ActiveRecord::RecordNotUnique) { Distillator::FetchCache.insert_all!([{ uri_key: KEY }]) }
  end
end
