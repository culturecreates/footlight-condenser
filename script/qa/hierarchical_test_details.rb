# Static input/oracle/mocking evidence. Does not execute DSL or inspect private
# fixtures; literals and helper references are symbolic, not runtime values.
require "csv"
require "json"
require "prism"
require "digest"

items = CSV.read(ARGV.fetch(0), headers: true).map(&:to_h)
details = {}
items.group_by { |item| item.fetch("file") }.each do |file, tests|
  result = Prism.parse_file(file)
  raise "Cannot parse #{file}" unless result.success?
  nodes = []
  walk = lambda { |node| nodes << node; node.compact_child_nodes.each { |child| walk.call(child) } }
  walk.call(result.value)
  definitions = nodes.select do |node|
    (node.is_a?(Prism::CallNode) && node.name == :test && node.block.is_a?(Prism::BlockNode)) ||
      (node.is_a?(Prism::DefNode) && node.name.to_s.start_with?("test_"))
  end
  tests.each do |test|
    line = test.fetch("line").to_i
    definition = definitions.select { |d| d.location.start_line <= line && d.location.end_line >= line }.min_by { |d| d.location.length }
    next unless definition
    body = definition.is_a?(Prism::CallNode) ? definition.block.body : definition.body
    children = []
    visit = lambda { |node| children << node; node.compact_child_nodes.each { |child| visit.call(child) } }
    visit.call(body) if body
    calls = children.grep(Prism::CallNode)
    details[test.fetch("id")] = {
      inputs: children.grep(Prism::StringNode).map(&:unescaped).reject(&:empty?).uniq.first(24).map { |s|
        { text: s.encode("UTF-8", invalid: :replace, undef: :replace).scrub[0, 180],
          raw_sha256: Digest::SHA256.hexdigest(s.b), valid_encoding: s.valid_encoding? }
      },
      call_names: calls.map { |call| call.name.to_s }.uniq.sort,
      assertions: calls.select { |call| call.name.to_s.match?(/\A(assert|refute|flunk)/) }.map { |call| call.location.slice[0, 280] }.uniq,
      mocks: calls.select { |call| %i[expects stubs stub stub_request stub_const].include?(call.name) }.map { |call| call.location.slice[0, 220] }.uniq,
      context: { file: file, source_line: line, source_sha256: test.fetch("source_sha256"), helper_expansion: "not_inferred", runtime_values: "not_recorded" }
    }
  end
end
raise "Incomplete static evidence" unless details.size == items.size
File.write(ARGV.fetch(1), JSON.generate(details) + "\n")
