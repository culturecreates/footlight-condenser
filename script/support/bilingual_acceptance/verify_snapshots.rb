#!/usr/bin/env ruby
# frozen_string_literal: true
require_relative "../../../config/boot"
require "active_support/all"
require "optparse"
require_relative "database"
options = {}
OptionParser.new do |p|
  p.on("--output PATH") { |v| options[:output] = v }
  p.on("--previous PATH") { |v| options[:previous] = v }
  p.on("--qa-tag TOKEN") { |v| options[:qa_tag] = v }
end.parse!
previous = JSON.parse(File.read(File.join(options.fetch(:previous), "report.json"))).fetch("database_evidence")
report = {}
{ "staging_snapshot" => ["proof3", previous.fetch("original_before")], "english_qa_snapshot" => [options.fetch(:qa_tag), nil] }.each do |name, (tag, old)|
  database = BilingualAcceptance::Database.new(tag: tag, host: ENV.fetch("PGHOST"), port: ENV.fetch("PGPORT"), executor_loopback: true)
  signature = database.signature(database.original)
  setting = database.with_connection(database.original, readonly: true) { |connection| connection.exec("SHOW default_transaction_read_only").getvalue(0, 0) }
  report[name] = { "database" => database.original, "signature" => signature, "read_only" => setting,
    "previous_signature_equal" => old ? signature == old : "not_previously_recorded", "status" => setting == "on" && (!old || signature == old) ? "PASS" : "FAIL" }
end
File.write(File.join(options.fetch(:output), "protected-databases.json"), JSON.pretty_generate(report))
puts JSON.generate(report.transform_values { |r| r.except("signature") })
