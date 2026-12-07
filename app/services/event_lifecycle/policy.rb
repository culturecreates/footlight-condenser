# frozen_string_literal: true

require "yaml"
require "json"
require "digest"

module EventLifecycle
  # Declarative policy only. Observations are extracted by the existing DSL.
  # Missing/invalid configuration never authorizes historical exclusion.
  class Policy
    Invalid = Class.new(ArgumentError)
    NotConfigured = Class.new(Invalid)
    PATH = Rails.root.join("config/event_lifecycle/policies.yml")
    MAX_BYTES = 65_536
    NUMERIC_LIMITS = {
      "max_evidence_age_days" => 1..36_500, "confirmed_recheck_days" => 1..365,
      "uncertain_recheck_days" => 1..365, "batch_size" => 1..50,
      "max_batch_seconds" => 1..180, "continuation_seconds" => 1..86_400,
      "max_batches" => 1..20
    }.freeze
    PROFILE_KEYS = (NUMERIC_LIMITS.keys + %w[mode undated recovery]).freeze
    attr_reader :seedurl, :profile, :configuration, :markers, :digest, :inherited

    def self.for(website, path: PATH)
      Registry.new(File.read(path, MAX_BYTES + 1)).for(website)
    rescue SystemCallError => error
      raise Invalid, "Historical policy configuration is unavailable (#{error.class})"
    end

    def self.identity_for(website)
      ["configured", self.for(website).digest]
    rescue Invalid
      ["unconfigured", Digest::SHA256.hexdigest(File.read(PATH, MAX_BYTES + 1))]
    rescue SystemCallError
      ["unavailable"]
    end

    def initialize(seedurl:, profile:, configuration:, markers:, inherited:)
      @seedurl, @profile, @inherited = seedurl.dup.freeze, profile.dup.freeze, inherited
      @configuration = freeze_tree(configuration.deep_dup)
      @markers = freeze_tree(markers.deep_dup)
      @digest = Digest::SHA256.hexdigest(JSON.generate(canonical(
        "schema_version" => 1, "seedurl" => seedurl, "profile" => profile,
        "configuration" => configuration, "markers" => markers))).freeze
      freeze
    end

    def marker(language)
      markers[language.to_s] || raise(Invalid, "No historical marker DSL configured for language #{language}")
    end

    private

    def freeze_tree(value)
      case value
      when Hash then value.each { |key, item| freeze_tree(key); freeze_tree(item) }
      when Array then value.each { |item| freeze_tree(item) }
      end
      value.freeze
    end

    def canonical(value)
      case value
      when Hash then value.keys.sort.to_h { |key| [key, canonical(value.fetch(key))] }
      when Array then value.map { |item| canonical(item) }
      else value
      end
    end

    class Registry
      def initialize(yaml)
        raise Invalid, "Historical policy YAML exceeds #{MAX_BYTES} bytes" unless yaml.is_a?(String) && yaml.bytesize <= MAX_BYTES
        # Psych safe_load rejects objects and aliases but accepts duplicate keys.
        # Reject those as well: a reviewed rule must have only one definition.
        tree = Psych.parse_stream(yaml)
        raise Invalid, "Historical policy requires exactly one YAML document" unless tree.children.one?
        validate_mapping_keys(tree)
        @data = YAML.safe_load(yaml, permitted_classes: [], permitted_symbols: [], aliases: false)
        mapping!(@data, %w[schema_version defaults profiles websites], "root", required: %w[schema_version defaults profiles websites])
        raise Invalid, "Unsupported historical policy schema_version" unless @data["schema_version"] == 1
        @defaults = @data.fetch("defaults")
        mapping!(@defaults, NUMERIC_LIMITS.keys, "defaults", required: NUMERIC_LIMITS.keys)
        numeric!(@defaults)
        @profiles = @data.fetch("profiles")
        named_mapping!(@profiles, "profiles")
        @profiles = @profiles.to_h do |name, values|
          mapping!(values, PROFILE_KEYS, "profile #{name}", required: %w[mode undated recovery])
          config = @defaults.merge(values)
          numeric!(config)
          raise Invalid, "Unknown historical policy mode" unless %w[publisher_marker past_dates].include?(config["mode"])
          raise Invalid, "Unknown undated policy" unless %w[hold allow_with_marker].include?(config["undated"])
          raise Invalid, "Dates-only policies cannot exclude undated pages" if config["mode"] == "past_dates" && config["undated"] != "hold"
          raise Invalid, "Unsupported archive recovery policy" unless config["recovery"] == "policy_archives_only"
          [name, config]
        end
        @sites = @data.fetch("websites")
        named_mapping!(@sites, "websites")
        @sites.each do |seedurl, site|
          raise Invalid, "Invalid Website seedurl in historical policy" unless seedurl.match?(/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/)
          mapping!(site, %w[profile inherit_qa markers], "Website #{seedurl}", required: %w[profile inherit_qa markers])
          raise Invalid, "Unknown historical profile for Website #{seedurl}" unless @profiles.key?(site["profile"])
          raise Invalid, "inherit_qa must be true or false" unless [true, false].include?(site["inherit_qa"])
          named_mapping!(site["markers"], "markers")
          site["markers"].each do |language, marker|
            raise Invalid, "Invalid historical marker language" unless language.match?(/\A[a-z]{2}(?:-[A-Za-z]{2})?\z/)
            mapping!(marker, %w[dsl equals label], "marker #{language}", required: %w[dsl equals])
            if marker.key?("label") && !(marker["label"].is_a?(String) && marker["label"].bytesize.between?(1, 200))
              raise Invalid, "Historical marker label must be a bounded string"
            end
            raise Invalid, "Historical marker requires a bounded DSL" unless marker["dsl"].is_a?(String) && marker["dsl"].bytesize.between?(1, 16_384)
            raise Invalid, "Historical marker requires explicit nonempty matching values" unless marker["equals"].is_a?(Array) &&
              marker["equals"].size.between?(1, 20) && marker["equals"].all? { |value| value.is_a?(String) && value.bytesize.between?(1, 1000) }
          end
          if @profiles.fetch(site["profile"])["mode"] == "publisher_marker" && site["markers"].empty?
            raise Invalid, "Publisher-marker profile requires marker DSLs"
          end
        end
      rescue Psych::Exception => error
        raise Invalid, "Invalid historical policy YAML (#{error.class})"
      end

      def for(website)
        inherited = website.test_copy_of_website_id.present?
        owner = inherited ? website.test_copy_of_website : website
        raise NotConfigured, "Historical policy source Website is unavailable" unless owner
        site = @sites[owner.seedurl]
        raise NotConfigured, "No historical policy configured for this Website" unless site
        raise NotConfigured, "Historical policy does not permit QA inheritance" if inherited && !site["inherit_qa"]
        raise Invalid, "Nested QA policy inheritance is not supported" if inherited && owner.test_copy_of_website_id.present?
        Policy.new(seedurl: owner.seedurl, profile: site.fetch("profile"),
          configuration: @profiles.fetch(site.fetch("profile")), markers: site.fetch("markers"), inherited: inherited)
      end

      private

      def mapping!(value, allowed, label, required: [])
        raise Invalid, "#{label} must be a mapping with string keys" unless value.is_a?(Hash) && value.keys.all? { |key| key.is_a?(String) }
        raise Invalid, "Unknown fields in #{label}" unless (value.keys - allowed).empty?
        raise Invalid, "Missing required fields in #{label}" unless (required - value.keys).empty?
      end

      def named_mapping!(value, label)
        mapping!(value, value.is_a?(Hash) ? value.keys : [], label)
        raise Invalid, "Invalid name in #{label}" unless value.keys.all? { |key| key.match?(/\A[a-zA-Z0-9_-]+\z/) }
      end

      def numeric!(value)
        NUMERIC_LIMITS.each do |key, range|
          raise Invalid, "#{key} must be an integer in #{range}" unless value[key].is_a?(Integer) && range.cover?(value[key])
        end
      end

      def validate_mapping_keys(node)
        if node.is_a?(Psych::Nodes::Mapping)
          keys = node.children.each_slice(2).map(&:first)
          raise Invalid, "Historical policy keys must be scalar strings" unless keys.all? { |key| key.is_a?(Psych::Nodes::Scalar) }
          raise Invalid, "Duplicate historical policy key" unless keys.map(&:value).uniq.size == keys.size
        end
        Array(node.children).each { |child| validate_mapping_keys(child) } if node.respond_to?(:children)
      end
    end
  end
end
