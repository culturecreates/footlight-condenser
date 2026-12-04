# Opt-in timing only; no new tests or production hooks.
require "test_helper"
require "json"
module ShadowTiming
  OBSERVATIONS = {}
  def before_setup
    @shadow_setup_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    super
  end
  def after_setup
    super
  ensure
    @shadow_setup_seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - @shadow_setup_started if @shadow_setup_started
  end
  def run
    super
  ensure
    ShadowTiming::OBSERVATIONS["#{self.class.name}##{name}"] = { setup_seconds: @shadow_setup_seconds }
  end
end
Minitest::Test.prepend(ShadowTiming)
Minitest.after_run do
  path = ENV.fetch("CONDENSER_SHADOW_TIMING")
  raise "Timing output exists" if File.exist?(path)
  File.write(path, JSON.generate(tests: ShadowTiming::OBSERVATIONS) + "\n")
end
