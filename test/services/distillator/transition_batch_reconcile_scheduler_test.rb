# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class Distillator::TransitionBatchReconcileSchedulerTest < ActiveJob::TestCase
  class MemoryRedis
    attr_reader :values

    def initialize
      @values = {}
    end

    def set(key, value, nx:, ex:)
      raise ArgumentError unless nx && ex.positive?
      return nil if @values.key?(key)

      @values[key] = value
      "OK"
    end

    # Sidekiq 8's RedisClientAdapter supports positional Redis commands. Deliberately
    # do not implement redis.eval(keys:, argv:) so incompatible calls fail in tests.
    def call(command, script, numkeys, key, token)
      raise ArgumentError, "Expected positional EVAL" unless command == "EVAL" && numkeys == 1
      raise ArgumentError, "Unexpected release script" unless script == Distillator::TransitionBatchReconcileScheduler::RELEASE_IF_OWNER
      return 0 unless @values[key] == token

      @values.delete(key)
      1
    end
  end

  setup do
    @redis = MemoryRedis.new
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
  end

  teardown { ActiveJob::Base.queue_adapter = @old_adapter }

  test "heartbeat reserves one queued reconciliation rather than adding duplicates" do
    with_redis do
      assert_difference -> { enqueued_jobs.size }, 1 do
        assert Distillator::TransitionBatchReconcileScheduler.enqueue_once!
        refute Distillator::TransitionBatchReconcileScheduler.enqueue_once!
        refute Distillator::TransitionBatchReconcileScheduler.enqueue_once!
      end
      assert_equal 1, @redis.values.size
      assert_match(/\A[0-9a-f]{32}\z/, enqueued_jobs.sole.fetch(:args).sole)
    end
  end

  test "successful completion permits another heartbeat enqueue" do
    with_redis do
      assert Distillator::TransitionBatchReconcileScheduler.enqueue_once!
      token = enqueued_jobs.sole.fetch(:args).sole
      Distillator::TransitionBatchReconcileScheduler.release!(token)
      assert Distillator::TransitionBatchReconcileScheduler.enqueue_once!
      assert_equal 2, enqueued_jobs.size
    end
  end

  test "a stale completion cannot remove a newer lease" do
    with_redis do
      assert Distillator::TransitionBatchReconcileScheduler.enqueue_once!
      old_token = enqueued_jobs.sole.fetch(:args).sole
      # Simulate Redis lease expiry while a job is stuck behind other work.
      @redis.values.clear
      assert Distillator::TransitionBatchReconcileScheduler.enqueue_once!
      new_token = enqueued_jobs.last.fetch(:args).sole
      Distillator::TransitionBatchReconcileScheduler.release!(old_token)
      assert_equal new_token, @redis.values.fetch(Distillator::TransitionBatchReconcileScheduler::RESERVATION_KEY)
    end
  end

  test "enqueue failure releases its reservation" do
    with_redis do
      Distillator::TransitionBatchReconcileJob.stub(:perform_later, ->(*) { raise IOError, "queue down" }) do
        assert_raises(IOError) { Distillator::TransitionBatchReconcileScheduler.enqueue_once! }
      end
      assert_empty @redis.values
      assert Distillator::TransitionBatchReconcileScheduler.enqueue_once!
    end
  end

  test "release uses Sidekiq 8 positional EVAL and only clears the matching owner" do
    with_redis do
      scheduler = Distillator::TransitionBatchReconcileScheduler
      assert scheduler.enqueue_once!
      token = enqueued_jobs.sole.fetch(:args).sole

      assert_equal 0, scheduler.release!("another-owner")
      assert_equal token, @redis.values.fetch(scheduler::RESERVATION_KEY)
      assert_equal 1, scheduler.release!(token)
      refute @redis.values.key?(scheduler::RESERVATION_KEY)
    end
  end

  test "an aborted ActiveJob enqueue does not strand a reservation" do
    with_redis do
      Distillator::TransitionBatchReconcileJob.stub(:perform_later, ->(*) { nil }) do
        assert_raises(RuntimeError) { Distillator::TransitionBatchReconcileScheduler.enqueue_once! }
      end
      assert_empty @redis.values
    end
  end

  test "interval is configurable and rejects invalid or unsafe values" do
    scheduler = Distillator::TransitionBatchReconcileScheduler
    assert_equal 60, scheduler.interval_seconds("60")
    assert_equal 120, scheduler.interval_seconds("120")
    assert_equal 3600, scheduler.interval_seconds("3600")
    assert_equal 120, scheduler.interval_seconds("0")
    assert_equal 120, scheduler.interval_seconds("3601")
    assert_equal 120, scheduler.interval_seconds("invalid")
  end

  private

  def with_redis(&block)
    Sidekiq.stub(:redis, ->(&work) { work.call(@redis) }, &block)
  end
end
