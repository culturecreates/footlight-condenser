# Structural evidence only. Similar bodies are candidates, not proof of
# subsumption: setup, data, consumers and execution paths can differ.
require "json"
require "prism"
require "digest"

inventory = JSON.parse(File.read(ARGV.fetch(0)))
inventory.fetch("tests").group_by { |item| item.fetch("file") }.each do |file, tests|
  next unless file.start_with?("test/") && File.file?(file)
  result = Prism.parse_file(file)
  raise "Cannot parse #{file}" unless result.success?
  definitions = []
  walk = lambda do |node|
    if (node.is_a?(Prism::CallNode) && node.name == :test && node.block.is_a?(Prism::BlockNode)) ||
        (node.is_a?(Prism::DefNode) && node.name.to_s.start_with?("test_"))
      definitions << node
    end
    node.compact_child_nodes.each { |child| walk.call(child) }
  end
  walk.call(result.value)
  tests.each do |item|
    node = definitions.select { |d| d.location.start_line <= item["line"] && d.location.end_line >= item["line"] }
      .min_by { |d| d.location.length }
    next unless node
    text = node.is_a?(Prism::CallNode) ? node.block.body&.location&.slice.to_s : node.body&.location&.slice.to_s
    tokens = Prism.lex(text).value.map(&:first).reject { |t| [:COMMENT, :NEWLINE, :IGNORED_NEWLINE, :EOF].include?(t.type) }
    item["body_sha256"] = Digest::SHA256.hexdigest(tokens.map { |t| "#{t.type}:#{t.value}" }.join("\n"))
    item["assertion_calls"] = text.scan(/\b(?:assert\w*|refute\w*|flunk)\b/).uniq.sort
    item["mock_calls"] = text.scan(/\b(?:expects|stubs|stub|stub_const|stub_request|mock)\b/).uniq.sort
    item["body_end_line"] = node.location.end_line
  end
end
File.write(ARGV.fetch(1), JSON.pretty_generate(inventory) + "\n")
