# frozen_string_literal: true

require "rails/test_unit/runner"

# Whole-file partition only. Use the actual default Rails discovery rather
# than guessing which files a plain guarded test run would load.
module CondenserTestPartition
  def self.remaining(focused)
    raise ArgumentError, "Provide unique whole test file paths" if focused.empty? || focused.uniq.size != focused.size
    if ENV.key?("DEFAULT_TEST") || ENV.key?("DEFAULT_TEST_EXCLUDE")
      raise ArgumentError, "Unset DEFAULT_TEST and DEFAULT_TEST_EXCLUDE for --then-rest"
    end

    all = Rails::TestUnit::Runner.send(:list_tests, []).to_a.uniq
    unless focused.all? { |path| File.file?(path) && all.include?(path) }
      raise ArgumentError, "Every focused path must be an exact whole file in the normal Rails test suite"
    end

    all - focused
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    puts CondenserTestPartition.remaining(ARGV)
  rescue ArgumentError => error
    warn error.message
    exit 2
  end
end
