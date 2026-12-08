# frozen_string_literal: true

require "ripper"

module Dsl
  # Lexical classes for read-only DSL displays. Does not evaluate Ruby, expand
  # library tokens, or alter the original DSL text.
  module ReadOnlySyntax
    EXPRESSION_TOKENS = /(?<string>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|
      (?<library>\$\$[A-Z][A-Z0-9_]*\$\$)|
      (?<variable>\$[a-zA-Z_]\w*)|
      (?<attribute>@[a-zA-Z_][\w:.-]*)|
      (?<function>\b(?:contains|starts-with|normalize-space|substring|text|position|last|not|count)\b(?=\s*\())|
      (?<number>\b\d+(?:\.\d+)?\b)/x.freeze

    RUBY_TOKEN_KINDS = {
      on_gvar: "variable", on_ivar: "variable", on_cvar: "variable",
      on_kw: "keyword", on_comment: "comment", on_int: "number", on_float: "number",
      on_rational: "number", on_imaginary: "number", on_const: "constant", on_label: "symbol",
      on_symbeg: "symbol", on_tstring_beg: "string", on_tstring_content: "string",
      on_tstring_end: "string", on_regexp_beg: "string", on_regexp_end: "string"
    }.freeze

    def self.tokens(text, instruction:)
      code = text.to_s
      return [[nil, code]] if code.empty?

      %w[ruby json].include?(instruction.to_s) ? ruby_tokens(code) : expression_tokens(code)
    end

    def self.expression_tokens(code)
      result = []
      cursor = 0
      code.to_enum(:scan, EXPRESSION_TOKENS).each do
        match = Regexp.last_match
        result << [nil, code[cursor...match.begin(0)]] if match.begin(0) > cursor
        kind = %w[string library variable attribute function number].find { |key| match[key] }
        result << [kind, match[0]]
        cursor = match.end(0)
      end
      result << [nil, code[cursor..]] if cursor < code.length
      result
    end

    def self.ruby_tokens(code)
      # Ripper columns are byte offsets, including in UTF-8 input.
      offsets = [0]
      code.each_line { |line| offsets << offsets.last + line.bytesize }
      result = []
      cursor = 0

      Ripper.lex(code).each do |(line, column), type, value, _state|
        start = offsets.fetch(line - 1) + column
        # Fail closed to plain escaped text if a partial/error token stream
        # would otherwise change or duplicate characters.
        return [[nil, code]] if start < cursor || code.byteslice(start, value.bytesize) != value

        result << [nil, code.byteslice(cursor, start - cursor)] if start > cursor
        kind = RUBY_TOKEN_KINDS[type]
        kind = "function" if type == :on_ident && code.byteslice(0, start).match?(/(?:\.|&\.)\s*\z/)
        result << [kind, value]
        cursor = start + value.bytesize
      end

      result << [nil, code.byteslice(cursor, code.bytesize - cursor)] if cursor < code.bytesize
      result.empty? ? [[nil, code]] : result
    rescue ArgumentError, EncodingError, IndexError
      [[nil, code]]
    end
  end
end
