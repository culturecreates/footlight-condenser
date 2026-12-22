# frozen_string_literal: true

require "json"
require "digest"
require "strscan"

module Distillator
  # Pure generation: no fetch, cache write, Webpage mutation, extraction or
  # publication. A caller must supply a verified complete collection snapshot.
  class VirtualDocumentGeneration
    Invalid = Class.new(ArgumentError)

    Document = Struct.new(:id, :body, :sha256, :verified_at, :changed_at, keyword_init: true)
    # The persistence boundary restores this minimal immutable last-good state.
    Previous = Struct.new(:collection_key, :id_key, :verified_at, :documents, :missing_ids, keyword_init: true)

    attr_reader :collection_key, :id_key, :raw_sha256, :collection_sha256, :verified_at,
                :documents, :present_ids, :missing_ids, :new_ids, :changed_ids, :unchanged_ids, :reappeared_ids

    # The collection is a set of objects keyed by stable source ID. Preprocess
    # sees that entire immutable set once; project sees a single record and the
    # resulting immutable JSON context. Neither callback may mutate the inputs.
    # Rebuild ALL present documents, including when the physical bytes did not
    # change (e.g. a projection rule changed). Only the projected bytes determine
    # each document's change timestamp.
    def initialize(snapshot_json:, collection_key:, verified_at:, complete:, previous: nil,
                   id_key: "id", allow_empty: false, preprocess: nil, project: nil)
      check(complete == true, "Collection completeness has not been established")
      check(snapshot_json.is_a?(String), "Expected JSON snapshot bytes")
      check(collection_key.is_a?(String) && !collection_key.strip.empty?, "Missing collection identity")
      check(id_key.is_a?(String) && !id_key.strip.empty?, "Missing record identity field")
      check(verified_at.is_a?(Time), "Missing verification timestamp")
      @collection_key = collection_key.dup.freeze
      @id_key = id_key.dup.freeze
      @verified_at = verified_at.getutc.freeze
      if previous
        check((previous.is_a?(self.class) || previous.is_a?(Previous)) && previous.collection_key == @collection_key &&
          previous.id_key == @id_key, "Previous generation belongs to another collection")
        check(@verified_at >= previous.verified_at, "Out-of-order collection verification")
      end

      snapshot_json = snapshot_json.dup.freeze
      records = JSON.parse(snapshot_json)
      reject_duplicate_members!(snapshot_json)
      check(records.is_a?(Array), "Expected a collection array")
      check(!records.empty? || allow_empty == true, "Empty collection requires explicit verification")
      indexed = {}
      records.each do |record|
        check(record.is_a?(Hash), "Expected a collection record object")
        id = record_id(record)
        check(!indexed.key?(id), "Duplicate record ID: #{id}")
        indexed[id] = canonicalize(record)
      end
      # Normalize object keys recursively. The top-level inventory is an ID
      # set, but arrays INSIDE records remain ordered, including paired values.
      indexed = immutable(indexed.sort.to_h)
      @raw_sha256 = Digest::SHA256.hexdigest(snapshot_json).freeze
      @collection_sha256 = digest(indexed).freeze

      context = preprocess ? immutable(canonicalize(preprocess.call(indexed))) : nil
      old = previous ? previous.documents : {}
      @present_ids = indexed.keys.freeze
      # Missing IDs are review evidence, not deletion instructions. Keep each
      # last-good document and its own old verified_at, even over many snapshots.
      @missing_ids = (old.keys - @present_ids).sort.freeze
      @reappeared_ids = (previous ? previous.missing_ids & @present_ids : []).freeze
      @new_ids, @changed_ids, @unchanged_ids = [], [], []
      generated = old.dup
      indexed.each do |id, record|
        projected = project ? project.call(record, context) : record
        check(projected.is_a?(Hash) && projected[@id_key].eql?(record[@id_key]),
          "Projection must preserve record identity: #{id}")
        body = JSON.generate(canonicalize(projected)).freeze
        hash = Digest::SHA256.hexdigest(body).freeze
        prior = old[id]
        if prior.nil?
          @new_ids << id
        elsif prior.sha256 == hash
          @unchanged_ids << id
        else
          @changed_ids << id
        end
        generated[id] = Document.new(id: id, body: body, sha256: hash, verified_at: @verified_at,
          changed_at: prior && prior.sha256 == hash ? prior.changed_at : @verified_at).freeze
      end
      @documents = generated.freeze
      @new_ids.freeze
      @changed_ids.freeze
      @unchanged_ids.freeze
      freeze
    rescue JSON::ParserError, JSON::GeneratorError, EncodingError => error
      raise Invalid, error.class.name
    end

    # Deliberately cannot resolve a missing record as fresh. The retained
    # document is accessible via documents only for last-good/review purposes.
    def current_document(id)
      documents[id.to_s] if present_ids.include?(id.to_s)
    end

    private

    def check(condition, message)
      raise Invalid, message unless condition
    end

    # json 2.12.x builds its Hash before invoking object_class, losing
    # duplicate members. Let JSON.parse validate the grammar, then check the
    # original tokens for member uniqueness without replacing the JSON parser.
    # Only tokens in the same object scope compete; decode escaped keys with
    # JSON.parse so "id" and "\u0069d" cannot evade the check.
    def reject_duplicate_members!(bytes)
      # Match JSON's interpretation of binary input and explicitly encoded
      # strings, while retaining the original bytes for the acquisition hash.
      text = if bytes.encoding == Encoding::BINARY
        bytes.dup.force_encoding(Encoding::UTF_8)
      elsif bytes.encoding == Encoding::UTF_8
        bytes
      else
        bytes.encode(Encoding::UTF_8)
      end
      check(text.valid_encoding?, "Invalid JSON encoding")
      scanner = StringScanner.new(text)
      scopes = []
      until scanner.eos?
        if scanner.skip(/[ \t\r\n]+/)
          next
        elsif scanner.skip(/\{/)
          scopes << {}
        elsif scanner.skip(/\[/)
          scopes << nil
        elsif scanner.skip(/[\]}]/)
          scopes.pop
        elsif (token = scanner.scan(/"(?:[^"\\]|\\.)*"/m))
          next unless scopes.last.is_a?(Hash) && scanner.check(/[ \t\r\n]*:/)
          key = JSON.parse(token)
          check(!scopes.last.key?(key), "Duplicate JSON member: #{key.inspect[0, 120]}")
          scopes.last[key] = true
        elsif scanner.skip(/[,:]/) || scanner.skip(/true|false|null|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/)
          next
        else
          raise Invalid, "Expected strict JSON tokens"
        end
      end
    end

    def record_id(record)
      value = record[@id_key]
      check(value.is_a?(Integer) || (value.is_a?(String) && !value.empty? && value == value.strip),
        "Missing or invalid record ID")
      value.to_s.dup.freeze
    end

    def digest(value)
      Digest::SHA256.hexdigest(JSON.generate(value))
    end

    def canonicalize(value)
      case value
      when Hash
        check(value.keys.all? { |key| key.is_a?(String) }, "Expected JSON object keys")
        value.keys.sort.to_h { |key| [key.dup, canonicalize(value[key])] }
      when Array
        value.map { |item| canonicalize(item) }
      when String
        value.dup
      when Integer, Float, TrueClass, FalseClass, NilClass
        value
      else
        raise Invalid, "Expected JSON values"
      end
    end

    def immutable(value)
      case value
      when Hash
        value.each { |key, item| key.freeze; immutable(item) }
      when Array
        value.each { |item| immutable(item) }
      end
      value.freeze
    end
  end
end
