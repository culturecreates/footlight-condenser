# frozen_string_literal: true

module Distillator
  module FootlightIdentityKey
    PATTERN = /\A(?:[a-zA-Z0-9-]|%[0-9a-fA-F]{2})(?:[a-zA-Z0-9_.-]|%[0-9a-fA-F]{2})*\z/.freeze
    def self.valid?(value) = value.is_a?(String) && value.match?(PATTERN)
  end
end
