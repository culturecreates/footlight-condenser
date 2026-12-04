# Audit-only path observations. Calls establish execution, not that an outcome
# was asserted or that all branches/worker threads were exercised.
require "test_helper"
require "json"

module HierarchicalPathObservations
  ROOT = Rails.root.to_s + "/"
  APP = ROOT + "app/"
  ENTRIES = {}

  def run
    observed = {}
    trace = TracePoint.new(:call) do |event|
      path = event.path
      next unless path.start_with?(APP)
      (observed[path.delete_prefix(ROOT)] ||= {})[event.method_id] = true
    end
    trace.enable(target_thread: Thread.current) { super }
  ensure
    trace&.disable
    HierarchicalPathObservations::ENTRIES["#{self.class.name}##{name}"] = observed.to_h.sort.to_h.transform_values { |methods| methods.keys.map(&:to_s).sort }
  end
end
Minitest::Test.prepend(HierarchicalPathObservations)

Minitest.after_run do
  destination = ENV.fetch("CONDENSER_CLUSTER_PATHS")
  raise "Path artifact already exists" if File.exist?(destination)
  File.write(destination, JSON.generate(schema_version: 1,
    scope: "Ruby calls in main test thread including setup/teardown; execution does not establish assertions or branch coverage",
    tests: HierarchicalPathObservations::ENTRIES) + "\n")
end
