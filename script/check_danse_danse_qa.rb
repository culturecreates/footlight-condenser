# frozen_string_literal: true

# Usage (from repo root, against the explicitly selected nonproduction QA DB):
#   bin/rails runner script/check_danse_danse_qa.rb
#
# No settings, event records, statements or import jobs are changed by this script.
# Fetching live pages may populate the ordinary fetch cache.
require "json"

abort "Refusing live Danse Danse check in production" if Rails.env.production?
website = Website.find_by!(seedurl: "dansedansetest-ca")
unless ResourceLists::DanseDanseKeyedPreview.eligible?(website)
  abort "Danse Danse QA acceptance requires the original-site-linked, unscheduled shadow QA copy"
end

result = ResourceLists::DanseDanseQaAcceptance.call(website: website)
puts JSON.pretty_generate(result.to_h)
exit(result.passed? ? 0 : 1)
