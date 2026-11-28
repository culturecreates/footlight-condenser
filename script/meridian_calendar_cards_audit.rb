# frozen_string_literal: true

# Offline inspection of saved HTML: no Rails database, refresh or network call.
require "json"
require "optparse"
require_relative "../config/environment"

captures = []
output = nil
OptionParser.new do |opts|
  opts.on("--html LANG:PAGE:PATH") do |spec|
    lang, page, path = spec.split(":", 3)
    abort "Invalid capture #{spec}" unless %w[en fr].include?(lang) && page.to_s.match?(/\A\d+\z/) && path.present?
    captures << { language: lang, expected_page: page.to_i, path: path }
  end
  opts.on("--json PATH") { |value| output = value }
end.parse!(ARGV)
abort "Unexpected arguments" unless ARGV.empty?
abort "Refusing production" if Rails.env.production?
abort "Expected at least one --html" if captures.empty?
abort "Refusing overwrite #{output}" if output && File.exist?(output)

report = { read_only: true, captures: [], grouped_node_identities: {},
  warning: "Operator-saved HTML is diagnostic; it does not prove complete live pagination or authorize import." }
captures.each do |capture|
  path = capture.fetch(:path)
  abort "Missing HTML #{path}" unless File.file?(path)
  result = ResourceLists::MeridianCalendarCardEvidence.call(
    html: File.binread(path), language: capture.fetch(:language))
  result[:expected_page] = capture.fetch(:expected_page)
  result[:path] = path
  if result[:page_number] != capture[:expected_page]
    result[:errors] << "active_page_mismatch"
    result[:status] = "blocked"
  end
  report[:captures] << result
  puts "#{capture[:language]} requested=#{capture[:expected_page]} active=#{result[:page_number]} status=#{result[:status]} main=#{result[:event_cards].size} featured_ignored=#{result[:featured_cards_ignored]} errors=#{result[:errors].inspect}"
end
valid = report[:captures].select { |capture| capture[:status] == "observed" }
report[:grouped_node_identities] = valid.flat_map do |capture|
  capture[:event_cards].map { |row| row.merge(language: capture[:language], page: capture[:page_number]) }
end.group_by { |row| row[:node_id] }.transform_values do |rows|
  { languages: rows.map { |row| row[:language] }.uniq.sort,
    urls: rows.map { |row| row[:url] }.uniq.sort,
    entries: rows }
end
report[:bilingual_node_candidates] = report[:grouped_node_identities].filter_map do |id, group|
  { node_id: id, urls: group[:urls] } if group[:languages] == %w[en fr]
end
puts "Bilingual node-ID matches in valid provided captures: #{report[:bilingual_node_candidates].size}"
if output
  File.write(output, JSON.pretty_generate(report) + "\n")
  puts "Saved #{output}"
end
