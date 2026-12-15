require "test_helper"
require "minitest/mock"

class Health::RankingAuditSchedulerTest < ActiveJob::TestCase
  self.fixture_table_names = []

  class MemoryRedis
    attr_reader :values
    def initialize = @values = {}
    def set(key, token, nx:, ex:)
      raise ArgumentError unless nx && ex.positive?
      return nil if values.key?(key)
      values[key] = token
      "OK"
    end
    def call(command, script, count, key, token)
      raise ArgumentError unless command == "EVAL" && count == 1 && script == Distillator::TransitionBatchReconcileScheduler::RELEASE_IF_OWNER
      return 0 unless values[key] == token
      values.delete(key)
      1
    end
  end

  test "daily scheduler coalesces heartbeat and restart deliveries and observes durable receipt" do
    redis = MemoryRedis.new
    day = HealthRankingAudit.today
    scheduler = Health::RankingAuditScheduler
    Sidekiq.stub(:redis, ->(&work) { work.call(redis) }) do
      assert scheduler.enqueue_due!
      refute scheduler.enqueue_due!
      first_token = redis.values.values.sole
      redis.values.clear # Simulate expired Redis lease or lost reservation.
      assert scheduler.enqueue_due!
      second_token = redis.values.values.sole
      scheduler.release!(day.iso8601, first_token)
      assert_equal second_token, redis.values.values.sole
      HealthRankingAudit.create!(scheduled_on: day, captured_at: Time.current, status: "passed", duration_ms: 1)
      scheduler.release!(day.iso8601, second_token)
      refute scheduler.enqueue_due!
      assert_empty redis.values
    end
  end

  test "enqueue failure releases reservation for retry" do
    redis = MemoryRedis.new
    Sidekiq.stub(:redis, ->(&work) { work.call(redis) }) do
      HealthRankingAuditJob.stub(:perform_later, ->(*) { raise IOError, "queue unavailable" }) do
        assert_raises(IOError) { Health::RankingAuditScheduler.enqueue_due! }
      end
      assert_empty redis.values
    end
  end
end
