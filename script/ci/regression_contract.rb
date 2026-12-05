# Ignore subprocess imports: one owner alone may emit this invocation's evidence.
if !ENV["REGRESSION_OWNER_PID"] || ENV["REGRESSION_OWNER_PID"] == Process.pid.to_s
  ENV["REGRESSION_OWNER_PID"] = Process.pid.to_s
# Opt-in, preloaded before definitions; never changes the ordinary Rails gate.
require "json"
require "digest"
require "set"
require "minitest"
require "minitest/test"
module RegressionContract
  ROOT = File.realpath(ENV.fetch("REGRESSION_ROOT")) + "/"
  CONTEXT = Hash.new { |h, k| h[k] = Set.new }
  TRACE = TracePoint.new(:class) do |event|
    file = File.expand_path(event.path)
    CONTEXT[event.self] << file.delete_prefix(ROOT) if file.start_with?(ROOT + "test/")
  end
  TRACE.enable
  def self.inventory
    hashes = {}
    Minitest::Runnable.runnables.flat_map do |suite|
      next [] unless suite.name && suite.respond_to?(:runnable_methods)
      context = suite.ancestors.flat_map { |ancestor| CONTEXT[ancestor].to_a }.uniq.sort
      suite.runnable_methods.map do |method|
        file, line = suite.instance_method(method).source_location
        path = File.expand_path(file).delete_prefix(ROOT)
        { id: "#{suite.name}##{method}", suite: suite.name, method: method, file: path, line: line,
          definition_files: (context + [path]).uniq.sort,
          source_sha256: (hashes[path] ||= Digest::SHA256.file(file).hexdigest) }
      end
    end.sort_by { |row| row[:id] }
  end
  def self.write(path, value)
    raise "Artifact already exists: #{path}" if File.exist?(path)
    temporary = path + ".writing"
    File.open(temporary, "w") { |f| f.write(JSON.pretty_generate(value) + "\n"); f.flush; f.fsync }
    File.rename(temporary, path)
  end
  module Selection
    def runnable_methods
      return super unless ENV["REGRESSION_SELECTION"]
      ids = RegressionContract.selected
      super.select { |method| ids.include?("#{name}##{method}") }
    end
  end
  def self.selected
    @selected ||= JSON.parse(File.read(ENV.fetch("REGRESSION_SELECTION"))).fetch("test_ids").to_set
  end
  class Reporter < Minitest::AbstractReporter
    def initialize
      @rows = []
    end
    def record(result)
      @rows << { id: "#{result.klass}##{result.name}", assertions: result.assertions, seconds: result.time,
        outcome: result.skipped? ? "skip" : result.passed? ? "pass" : result.error? ? "error" : "failure",
        failure_classes: result.failures.map { |failure| failure.class.name },
        skip_classes: result.skipped? ? result.failures.map { |failure| failure.class.name } : [],
        skip_reason_sha256: result.skipped? ? Digest::SHA256.hexdigest(result.failures.map(&:message).join("\n")) : nil }
    end
    def report
      RegressionContract.write(ENV.fetch("REGRESSION_RESULTS"), tests: @rows)
    end
  end
end
Minitest::Test.singleton_class.prepend(RegressionContract::Selection)
module Minitest
  def self.plugin_regression_contract_init(_options)
    reporter << RegressionContract::Reporter.new
  end
end
Minitest.extensions << "regression_contract"
Minitest.after_run do
  RegressionContract::TRACE.disable
  if ENV["REGRESSION_INVENTORY"]
    RegressionContract.write(ENV.fetch("REGRESSION_INVENTORY"), schema_version: 1,
      collection: "runtime_discovery_without_execution", tests: RegressionContract.inventory)
  end
end

end
