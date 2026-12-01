# frozen_string_literal: true

# Invoked only by the verified local QA wrapper --snapshot.
# Reads the original Danse Danse Website on the same local development DB;
# writes a private JSON fixture under tmp; never mutates the database.
require "json"
require "fileutils"

abort "Use bash script/run_danse_danse_qa.sh --snapshot" unless
  Rails.env.development? && ENV["CONDENSER_DANSE_DANSE_QA_DB"].present?

qa = Website.find_by!(seedurl: "dansedansetest-ca")
abort "QA website is not the expected unscheduled shadow copy" unless
  ResourceLists::DanseDanseKeyedPreview.eligible?(qa)

original = qa.test_copy_of_website
abort "Original Danse Danse website is missing" unless original&.seedurl == "dansedanse-ca"

snapshot = ResourceLists::DanseDanseParitySnapshot.capture(website: original)
# Keep actual algorithms and cache contents local. They may contain private
# addresses, embedded tokens, or other data not suitable for repository commits.
directory = Rails.root.join("tmp", "danse-danse-parity")
FileUtils.mkdir_p(directory, mode: 0o700)
File.chmod(0o700, directory)
timestamp = Time.now.utc.strftime("%Y%m%dT%H%M%SZ")
path = directory.join("original-#{timestamp}-#{Process.pid}.json")
File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
  file.write(JSON.pretty_generate(snapshot))
end
puts JSON.generate(path: path.to_s, original_seedurl: original.seedurl,
  webpages: snapshot.fetch("webpages").length,
  sources: snapshot.fetch("sources").length,
  statements: snapshot.fetch("webpages").sum { |page| page.fetch("statements").length })
