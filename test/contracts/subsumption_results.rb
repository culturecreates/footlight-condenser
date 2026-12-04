# Opt-in reporter for controlled audit runs, not a test or a production hook.
require "test_helper"
require "json"

module Minitest
  class SubsumptionReporter < AbstractReporter
    def initialize
      @observations = []
    end

    def record(result)
      @observations << { id: "#{result.klass}##{result.name}", assertions: result.assertions,
        seconds: result.time, outcome: result.skipped? ? "skip" : result.passed? ? "pass" : result.error? ? "error" : "failure",
        failure_classes: result.failures.map { |failure| failure.class.name } }
    end

    def report
      path = ENV.fetch("CONDENSER_AUDIT_RESULTS")
      raise "Audit result already exists" if File.exist?(path)
      File.write(path, JSON.pretty_generate(tests: @observations) + "\n")
    end
  end

  def self.plugin_subsumption_init(_options)
    reporter << SubsumptionReporter.new
  end
end
Minitest.extensions << "subsumption"
