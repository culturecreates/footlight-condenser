# frozen_string_literal: true
require_relative "database"

module BilingualAcceptance
  class Workflow
    BASELINE_REF = "b47f884bf5bacc357636777db2e6b154beeeba78"
    def self.call(inputs:, options:)
      root = File.expand_path("../../..", __dir__)
      output = File.expand_path(options.fetch(:output))
      FileUtils.mkdir_p(output, mode: 0o700)
      database = Database.new(tag: options.fetch(:tag), host: options.fetch(:host), port: options.fetch(:port), executor_loopback: options[:executor_loopback])
      evidence = database.prepare!(inputs: inputs, output: output)
      baseline = File.join(output, "private-baseline-code")
      FileUtils.mkdir_p(baseline, mode: 0o700)
      archive = File.join(output, "private-baseline-code.tar")
      database.command!(["git", "archive", "--format=tar", "--output", archive, BASELINE_REF,
        "app", "config", "lib", "shared", "Gemfile", "Gemfile.lock", "Rakefile", "config.ru", "bin", "db/schema.rb"])
      database.command!(["tar", "-xf", archive, "-C", baseline])
      phase_script = File.join(__dir__, "rails_phase.rb")
      original_output = File.join(output, "original")
      migrated_output = File.join(output, "migrated")
      database.command!([RbConfig.ruby, phase_script, "--app-root", baseline, "--output", original_output, "--phase", "original"], env: database.env_for(database.original))
      # Preserve repository schema.rb. A restored database's unrelated index
      # rendering must never be committed as a schema change.
      database.command!([RbConfig.ruby, "bin/rails", "db:migrate"], env: database.env_for(database.work).merge("SCHEMA" => File.join(output, "private-work-schema.rb")))
      evidence["work_schema"] = database.schema_info(database.work)
      database.command!([RbConfig.ruby, phase_script, "--app-root", root, "--output", migrated_output, "--phase", "migrated"], env: database.env_for(database.work))
      database.command!([RbConfig.ruby, File.join(__dir__, "extract_phase.rb"), "--inputs", inputs.directory, "--output", output], env: database.env_for(database.work))
      database.command!([RbConfig.ruby, File.join(__dir__, "discovery_phase.rb"), "--inputs", inputs.directory, "--output", output], env: database.env_for(database.work))
      database.command!([RbConfig.ruby, File.join(__dir__, "lifecycle_phase.rb"), "--output", output], env: database.env_for(database.work))
      database.command!([RbConfig.ruby, File.join(__dir__, "import_phase.rb"), "--inputs", inputs.directory, "--output", output], env: database.env_for(database.work))
      improved_output = File.join(output, "improved-historical")
      FileUtils.mkdir_p(improved_output, mode: 0o700)
      database.command!([RbConfig.ruby, File.join(__dir__, "import_phase.rb"), "--dates-recipe", "--inputs", inputs.directory, "--output", improved_output], env: database.env_for(database.work))
      database.verify_unchanged!
      evidence.merge("baseline_code_commit" => BASELINE_REF)
    end
  end
end
