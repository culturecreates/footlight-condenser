# Opt-in audit collector, deliberately not named *_test.rb. The guarded runner
# loads the real suite with an impossible name filter: no tests are executed.
require "test_helper"
require "json"
require "digest"

Minitest.after_run do
  destination = ENV.fetch("CONDENSER_TEST_INVENTORY")
  raise "Inventory must not replace an existing artifact" if File.exist?(destination)
  root = Rails.root.to_s + "/"
  tests = Minitest::Runnable.runnables.flat_map do |suite|
    next [] unless suite.name && suite.respond_to?(:runnable_methods)
    suite.runnable_methods.map do |method|
      file, line = suite.instance_method(method).source_location
      { id: "#{suite.name}##{method}", suite: suite.name, method: method,
        file: file&.delete_prefix(root), line: line,
        source_sha256: (Digest::SHA256.file(file).hexdigest if file && File.file?(file)) }
    end
  end.sort_by { |item| item.fetch(:id) }
  raise "No runnable tests were discovered" if tests.empty?
  raise "Duplicate runtime identifiers" unless tests.map { |item| item[:id] }.uniq.size == tests.size
  File.write(destination, JSON.pretty_generate(schema_version: 1,
    collection: "runtime_discovery_without_execution", tests: tests) + "\n")
end
