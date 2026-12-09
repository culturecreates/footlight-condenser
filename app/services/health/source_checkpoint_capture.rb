require "digest"
require "json"

module Health
  # Explicit operator checkpoint only. Never invoked by a save, preview, GET,
  # scheduled job, or serving-mode transition. Compare against the immediately
  # preceding retained checkpoint, so A -> B -> A remains three boundaries.
  class SourceCheckpointCapture
    VERSION = 1
    FIELDS = %w[property_id language selected render_js auto_review algorithm_digest].freeze

    def self.call(website:)
      website.with_lock do
        previous = HealthSourceCheckpoint.where(website_id: website.id).order(id: :desc).first
        sources = website.sources.reorder(:id).lock.pluck(:id, :property_id, :language, :selected, :render_js, :auto_review, :algorithm_value)
          .to_h do |id, *values, algorithm|
            [id.to_s, FIELDS.zip([*values, (Digest::SHA256.hexdigest(algorithm) unless algorithm.nil?)]).to_h]
          end
        digest = Digest::SHA256.hexdigest(JSON.generate([VERSION, sources]))
        next previous if previous&.payload_version == VERSION && previous.configuration_digest == digest

        comparable = previous&.payload_version == VERSION
        prior = comparable ? previous.payload.fetch("sources") : {}
        added = sources.keys - prior.keys
        removed = prior.keys - sources.keys
        changed = (sources.keys & prior.keys).filter_map do |id|
          fields = FIELDS.select { |field| sources.fetch(id)[field] != prior.fetch(id)[field] }
          [id, fields] if fields.any?
        end.to_h
        HealthSourceCheckpoint.create!(website: website, captured_at: Time.current,
          payload_version: VERSION, configuration_digest: digest,
          payload: { "scope" => "owned_source_settings", "basis" => "explicit_checkpoint",
            "qa_copy" => website.test_copy_of_website_id.present?, "previous_checkpoint_id" => previous&.id,
            "previous_comparable" => !!comparable, "sources" => sources,
            "added_source_ids" => added.map(&:to_i), "removed_source_ids" => removed.map(&:to_i),
            "changed_source_fields" => changed, "changed_source_count" => changed.size })
      end
    end
  end
end
