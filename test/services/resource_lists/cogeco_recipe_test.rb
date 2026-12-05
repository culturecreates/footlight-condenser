require "test_helper"

class ResourceLists::CogecoRecipeTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  def extract(rows)
    html = "<html><body>#{rows}</body></html>"
    Dsl::Core::AlgorithmRunner.new(url: "https://www.amphitheatrecogeco.com/en/shows/example", render_js: false,
      scrape_options: {}, tracer: Dsl::Tracing::NullTracer.new).run(ResourceLists::CogecoRecipe::DATES_DSL, snapshot_html: html)
  end
  def row(date, doors, show)
    "<ul class='show_times__wrapper additional'><li>#{date}</li><li>#{doors}</li><li>#{show}</li></ul>"
  end
  test "English doors time cannot replace show time" do
    assert_equal ["April 9th, 2027, 8:00 PM"], extract(row("April 9<sup>th</sup>, 2027", "Doors : 7:00 PM", "Show : 8:00 PM"))
  end
  test "French show time excludes Portes and duplicate responsive blocks" do
    block = row("9 avril 2027", "Portes : 19h00", "Spectacle : 20h00")
    assert_equal ["9 avril 2027, 20h00"], extract(block + block)
  end
  test "different performances retain their own date and time" do
    assert_equal ["April 9, 2027, 8:00 PM", "April 10, 2027, 2:00 PM"],
      extract(row("April 9, 2027", "Doors : 7:00 PM", "Show : 8:00 PM") + row("April 10, 2027", "Doors : 1:00 PM", "Show : 2:00 PM"))
  end
  test "doors without a show time and ambiguous dates abort rather than invent midnight" do
    [row("April 9, 2027", "Doors : 7:00 PM", ""), row("April 9, 2027", "April 10, 2027", "Show : 8:00 PM")].each do |block|
      assert_equal "abort_update", extract(block).first
    end
  end
  test "missing show blocks are empty evidence and never expiry proof" do
    assert_equal [], extract("<p>Schedule not available</p>")
  end
  test "date ranges stay reviewable rather than becoming one guessed performance" do
    ["Du 16 au 18 septembre, 2027", "From September 16 to 18, 2026"].each do |date|
      assert_equal "abort_update", extract(row(date, "Doors : 7:00 PM", "Show : 8:00 PM")).first
    end
  end

end
