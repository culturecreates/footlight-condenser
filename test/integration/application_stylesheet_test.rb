require "test_helper"

# Resolve the actual stylesheet before rendering any layout. Report the
# compiler's original error instead of dozens of downstream layout errors.
class ApplicationStylesheetTest < ActiveSupport::TestCase
  test "application stylesheet compiles and is reachable through the asset manifest" do
    environment = Rails.application.assets
    assert environment, "Test asset environment is unavailable"
    asset = environment.find_asset("application.css")
    assert asset, "Sprockets could not resolve application.css"
    assert_includes asset.source, ".website-operations-metrics"
    declared = []
    Rails.application.assets_manifest.find("application.css") { |entry| declared << entry.logical_path }
    assert_includes declared, "application.css"
  end
end
