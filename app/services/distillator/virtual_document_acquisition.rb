# frozen_string_literal: true

module Distillator
  # Explicit collection acquisition using the ordinary paced fetch/cache path.
  # No inference of publisher completeness from a successful HTTP response.
  class VirtualDocumentAcquisition
    Invalid = VirtualDocumentGeneration::Invalid
    Result = Data.define(:snapshot, :input)

    def self.call(collection:, attempt_key:, projection_revision:, complete:, allow_empty: false,
                  preprocess: nil, project: nil)
      raise Invalid, "Collection completeness not established" unless complete == true
      # Validate current root ownership before making a request.
      VirtualDocumentStore.current_generation(collection: collection)
      started_at = Time.current.floor(6)
      runner = Dsl::Core::AlgorithmRunner.new(url: collection.source_url, render_js: false,
        tracer: Dsl::Tracing::NullTracer.new, scrape_options: {
          website: collection.website, website_id: collection.website_id, force_scrape: true,
          force_scrape_every_hrs: 0, include_fragment: false, json_post: false, use_phantomjs: false,
          log_context: { webpage_id: collection.resource_list_id, website_id: collection.website_id }
        })
      response = runner.refetch_source
      raise Distillator::Pacing::Context.current.deferral if Distillator::Pacing::Context.current&.deferral
      verified_at = verified_timestamp!(collection, response, started_at)
      snapshot = VirtualDocumentStore.activate!(collection: collection, snapshot_json: response.fetch(:body),
        verified_at: verified_at, complete: complete, attempt_key: attempt_key, projection_revision: projection_revision,
        allow_empty: allow_empty, preprocess: preprocess, project: project)
      Result.new(snapshot: snapshot, input: VirtualDocumentInput.for_collection!(collection: collection,
        snapshot: snapshot, response: response))
    end

    def self.verified_timestamp!(collection, response, started_at)
      raise Invalid, "Missing physical acquisition response" unless response.is_a?(Hash)
      meta = response[:wringer].to_h.with_indifferent_access
      signals = meta[:signals].to_h.with_indifferent_access
      unless response[:status].to_s == "ok" && response[:http_code].to_i.between?(200, 299) &&
          response[:body].is_a?(String) && meta[:cache_hit] == false &&
          meta[:source_timestamp_basis] == "distillator_cache_success" &&
          !Distillator::BooleanParam.parse(signals[:last_good_preserved_failure])
        raise Invalid, "Fresh physical collection acquisition not confirmed"
      end
      evidence = Statements::FetchProvenance.document(collection.source_url, response)
      timestamp = case meta[:backend]
      when "native" then evidence[:source_fetched_at]
      when "legacy" then evidence[:wringer_reported_origin_success_at]
      end
      verified_at = Time.iso8601(timestamp.to_s)
      unless verified_at >= started_at && verified_at <= Time.current + 1.second
        raise Invalid, "Physical collection verification is stale or ambiguous"
      end
      verified_at
    rescue ArgumentError => error
      raise error if error.is_a?(Invalid)
      raise Invalid, "Physical collection verification timestamp unavailable"
    end
    private_class_method :verified_timestamp!
  end
end
