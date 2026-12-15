# frozen_string_literal: true

module CondenserLocalTest
  # Compare the schema DSL conservatively, without evaluating arbitrary Ruby.
  # Only declaration order within a table, top-level declaration order, comments,
  # and the known Heroku/local extension placement are ignored. Column options,
  # types, index column order, predicates, FK targets and constraint expressions
  # remain significant. Unsupported syntax fails closed.
  module SchemaStructure
    # Exact equivalent PostgreSQL deparser forms observed for these three
    # constraints. Never normalize arbitrary SQL expressions or enum values.
    CONSTRAINT_SERIALIZATIONS = {
      %q(t.check_constraint "action::text = ANY (ARRAY['pair'::character varying::text, 'unpair'::character varying::text, 'automatic'::character varying::text])", name: "pairing_review_action_allowed") =>
        %q(t.check_constraint "action::text = ANY (ARRAY['pair'::character varying, 'unpair'::character varying, 'automatic'::character varying]::text[])", name: "pairing_review_action_allowed"),
      %q(t.check_constraint "status::text = ANY (ARRAY['verified'::character varying::text, 'blocked'::character varying::text, 'inconclusive'::character varying::text])", name: "pairing_verification_run_status_allowed") =>
        %q(t.check_constraint "status::text = ANY (ARRAY['verified'::character varying, 'blocked'::character varying, 'inconclusive'::character varying]::text[])", name: "pairing_verification_run_status_allowed"),
      %q(t.check_constraint "pairing_verification_mode::text = ANY (ARRAY['fast'::character varying::text, 'strict'::character varying::text])", name: "website_pairing_verification_mode_allowed") =>
        %q(t.check_constraint "pairing_verification_mode::text = ANY (ARRAY['fast'::character varying, 'strict'::character varying]::text[])", name: "website_pairing_verification_mode_allowed")
    }.freeze

    module_function

    def parse(source)
      entries = []
      table = nil
      header = false
      finished = false
      source.each_line do |raw|
        line = raw.strip
        raise ArgumentError, "Schema dumper reported an incomplete table: #{line}" if line.match?(/\A#\s*Could not dump table/i)
        next if line.empty? || line.start_with?("#")
        raise ArgumentError, "Unexpected schema content after end: #{line}" if finished
        if !header
          raise ArgumentError, "Unexpected schema header: #{line}" unless line.match?(/\AActiveRecord::Schema\[[0-9.]+\]\.define\(version: [0-9_]+\) do\z/)
          header = true
        elsif table
          if line == "end"
            entries.concat(table)
            table = nil
          elsif line.match?(/\At\.[a-z_]+ /)
            # PostgreSQL versions differ in redundant parentheses around the
            # simple range predicates in these two constraints only.
            if line.match?(/\At\.check_constraint .*name: "(?:website_business_importance_range|health_portfolio_item_business_importance_range)"\z/)
              line = line.gsub(/\((business_importance (?:>= 0|<= 99))\)/, '\\1')
            end
            line = CONSTRAINT_SERIALIZATIONS.fetch(line, line)
            table << [table.first.first, line]
          else
            raise ArgumentError, "Unsupported table declaration: #{line}"
          end
        elsif line == "end"
          finished = true
        elsif line.match?(/\Acreate_table "[^"]+", .* do \|t\|\z/)
          table = [[line, ""]]
        elsif line == 'create_schema "heroku_ext"'
          # Hosting-specific namespace. The actual required extension is checked.
          next
        elsif line.match?(/\Aenable_extension "(?:(?:heroku_ext|public)\.)?pg_stat_statements"\z/)
          entries << ["extension", "pg_stat_statements"]
        elsif line.match?(/\Aenable_extension "(?:pg_catalog\.)?plpgsql"\z/)
          entries << ["extension", "plpgsql"]
        elsif line.match?(/\A(?:create_schema|enable_extension|add_foreign_key) /)
          entries << ["top", line]
        else
          raise ArgumentError, "Unsupported schema declaration: #{line}"
        end
      end
      raise ArgumentError, "Incomplete schema" unless header && finished && table.nil?
      entries.sort
    end

    def version(source)
      match = source.match(/^ActiveRecord::Schema\[[0-9.]+\]\.define\(version: ([0-9_]+)\) do$/)
      raise ArgumentError, "Cannot read schema version" unless match
      Integer(match[1].delete("_"), 10)
    end

    def verify!(expected, actual, label:)
      left, right = parse(expected), parse(actual)
      return if left == right
      missing = left - right
      extra = right - left
      warn "#{label}: schema structure differs from committed expectations."
      missing.first(12).each { |entry| warn "  Expected: #{entry.join(' / ')}" }
      extra.first(12).each { |entry| warn "  Actual:   #{entry.join(' / ')}" }
      raise ArgumentError, "#{label}: schema verification failed; fingerprints not certified"
    end
  end
end
