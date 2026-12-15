# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../script/support/schema_structure"

class SchemaStructureTest < Minitest::Test
  def schema(body)
    "ActiveRecord::Schema[8.0].define(version: 2026_12_15_040000) do\n#{body}\nend\n"
  end

  def test_order_and_known_extension_placement_are_equivalent
    left = schema(<<~DSL)
      create_schema "heroku_ext"
      enable_extension "heroku_ext.pg_stat_statements"
      create_table "websites", force: :cascade do |t|
        t.integer "business_importance", default: 0, null: false
        t.string "name"
        t.check_constraint "business_importance >= 0 AND business_importance <= 99", name: "website_business_importance_range"
      end
    DSL
    right = schema(<<~DSL)
      enable_extension "public.pg_stat_statements"
      create_table "websites", force: :cascade do |t|
        t.string "name"
        t.integer "business_importance", default: 0, null: false
        t.check_constraint "(business_importance >= 0) AND (business_importance <= 99)", name: "website_business_importance_range"
      end
    DSL
    assert_equal CondenserLocalTest::SchemaStructure.parse(left), CondenserLocalTest::SchemaStructure.parse(right)
    refute_equal CondenserLocalTest::SchemaStructure.parse(left), CondenserLocalTest::SchemaStructure.parse(right.sub("<= 99", "<= 100"))
    refute_equal CondenserLocalTest::SchemaStructure.parse(left), CondenserLocalTest::SchemaStructure.parse(right.sub("null: false", "null: true"))
  end

  def test_exact_postgresql_constraint_serializations_are_equivalent
    pairs = CondenserLocalTest::SchemaStructure::CONSTRAINT_SERIALIZATIONS
    assert_equal 13, pairs.size
    pairs.each do |old, modern|
      make = ->(line) { schema("create_table \"websites\", force: :cascade do |t|\n  #{line}\nend") }
      assert_equal CondenserLocalTest::SchemaStructure.parse(make.call(old)), CondenserLocalTest::SchemaStructure.parse(make.call(modern))
      changed = modern.sub(/'[^']+'/, "'unexpected'")
      refute_equal CondenserLocalTest::SchemaStructure.parse(make.call(old)), CondenserLocalTest::SchemaStructure.parse(make.call(changed))
      if modern.start_with?("t.index ")
        refute_equal CondenserLocalTest::SchemaStructure.parse(make.call(old)),
          CondenserLocalTest::SchemaStructure.parse(make.call(modern.sub("unique: true", "unique: false")))
      end
      if modern.include?("'stored_pages'")
        refute_equal CondenserLocalTest::SchemaStructure.parse(make.call(old)),
          CondenserLocalTest::SchemaStructure.parse(make.call(modern.sub(" AND ", " OR ")))
      end
    end
  end

  def test_unknown_syntax_refuses_instead_of_ignoring
    assert_raises(ArgumentError) { CondenserLocalTest::SchemaStructure.parse(schema('execute "DROP TABLE websites"')) }
    assert_raises(ArgumentError) { CondenserLocalTest::SchemaStructure.parse(schema('# Could not dump table "websites"')) }
    assert_raises(ArgumentError) { CondenserLocalTest::SchemaStructure.parse(schema('create_table "websites", force: :cascade do |t|')) }
  end
end
