# frozen_string_literal: true

module ResourceLists
  # Map original Event URI List keys to deterministic QA-only RDF identities.
  # The copied Source DSL remains untouched; only its saved result is remapped.
  # Hash the original raw key, not an expanded CURIE, to match CreateTestCopy.
  class QaCopyUriList
    InvalidIdentity = Class.new(StandardError)

    def self.call(website:, values:)
      new(website: website).call(values)
    end

    def initialize(website:)
      @website = website
    end

    def call(values)
      return values unless @website.test_copy_of_website_id.present?

      originals = case values
        when Array then values
        when String then [values]
        else raise InvalidIdentity, "QA URI List must contain RDF identity strings"
      end
      unless originals.all? { |value| value.is_a?(String) && value.present? }
        raise InvalidIdentity, "QA URI List has a blank or non-string RDF identity"
      end

      originals.map { |value| translate(value) }
    end

    private

    def translate(value)
      qa_prefix = "http://kg.footlight.io/resource/#{@website.seedurl}_"
      return value if value.start_with?(qa_prefix)

      # A new ResourceList DSL may generate identities directly in this QA
      # site's namespace. Expand the CURIE without rehashing it. Legacy
      # original-site identities still take the existing deterministic hash
      # translation below, so cloned statements retain their identities.
      qa_curie_prefix = "footlight:#{@website.seedurl}_"
      if value.start_with?(qa_curie_prefix)
        key = value.delete_prefix(qa_curie_prefix)
        raise InvalidIdentity, "QA URI List has an invalid RDF identity key" unless key.match?(/\\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\\z/)
        return "#{qa_prefix}#{key}"
      end

      seed = @website.test_copy_of_website.seedurl
      # Older DSLs sometimes use a domain-shaped prefix instead of a
      # normalized seedurl (site.ca rather than site-ca).
      domain_seed = seed.sub(/-(ca|com|org|net|io|fr|uk)\z/, '.\\1')
      prefixes = [seed, domain_seed].uniq.flat_map do |stem|
        ["footlight:#{stem}_", "http://kg.footlight.io/resource/#{stem}_",
          "https://kg.footlight.io/resource/#{stem}_"]
      end
      unless prefixes.any? { |prefix| value.start_with?(prefix) }
        raise InvalidIdentity, "QA URI List contains an identity outside the original website namespace"
      end

      Websites::CreateTestCopy.test_uri(value, seedurl: @website.seedurl)
    end
  end
end
