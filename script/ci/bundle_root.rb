# ruby/setup-ruby configures the installation root. Bundler.bundle_path also
# appends ruby/<ABI>, which must never be fed back into BUNDLE_PATH.
require "bundler"
configured = Bundler.settings[:path]
abort "CI bundle installation root is not configured" if configured.nil? || configured.empty?
puts File.expand_path(configured)
