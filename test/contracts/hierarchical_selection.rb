# Audit-only selection, equivalent to a name filter but without enormous argv.
require "test_helper"
require "json"
require "set"
module HierarchicalSelection
  IDS = JSON.parse(File.read(ENV.fetch("CONDENSER_CLUSTER_SELECTION"))).fetch("test_ids").to_set
  def runnable_methods
    super.select { |method| HierarchicalSelection::IDS.include?("#{name}##{method}") }
  end
end
Minitest::Test.singleton_class.prepend(HierarchicalSelection)
