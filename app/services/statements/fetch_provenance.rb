require "digest"
require "json"
require "addressable/uri"
require "time"

module Statements
  class FetchProvenance
    MAX_DEPENDENCIES = 20
    MAX_EXECUTIONS = 20
    MAX_ASSERTIONS = 20

    def self.document(url, result)
      metadata = result[:wringer].to_h.with_indifferent_access
      body = result[:body]
      {
        identity: Digest::SHA256.hexdigest(url.to_s),
        host: host_for(url),
        cache_id: metadata[:cache_id],
        fingerprint: (Digest::SHA256.hexdigest(body) if body.is_a?(String)),
        source_fetched_at: metadata[:source_fetched_at],
        source_timestamp_basis: metadata[:source_timestamp_basis],
        wringer_reported_origin_success_at: wringer_origin_success(result, metadata),
        backend: metadata[:backend] || metadata.dig(:signals, :fetch_backend),
        http_status: result[:http_code],
        result: result[:status].to_s,
        usage: { true => "cached", false => "fetched" }[metadata[:cache_hit]]
      }.compact
    end

    # Local cache acceptance is not Wringer's upstream observation. Retain
    # explicit upstream metadata only for an accepted legacy body with a
    # matching recorded profile and successful upstream attempt. Never
    # attribute new origin evidence to retained last-good failure content.
    # The existing source_fetched_at/usage contract is deliberately unchanged.
    def self.wringer_origin_success(result, metadata)
      signals = metadata[:signals].to_h.with_indifferent_access
      return unless metadata[:source_timestamp_basis] == "distillator_cache_success" &&
        metadata[:backend] == "legacy" && signals[:fetch_backend] == "legacy" &&
        signals.dig(:body_profile, :backend) == "legacy" &&
        !Distillator::BooleanParam.parse(signals[:last_good_preserved_failure]) &&
        result[:status].to_s == "ok" && result[:body].is_a?(String) && result[:body].present?

      headers = Distillator::FetchService.normalize_headers(result[:headers])
      return unless Array(headers[:x_wringer_upstream_status]).first.to_i.between?(200, 299)
      attempt = Time.iso8601(Array(headers[:x_wringer_last_attempt_at]).first.to_s)
      success = Time.iso8601(Array(headers[:x_wringer_last_success_at]).first.to_s)
      accepted = Time.iso8601(metadata[:source_fetched_at].to_s)
      return unless success >= attempt && success <= accepted + 1.second

      success.utc.iso8601(6)
    rescue ArgumentError, TypeError
      nil
    end
    private_class_method :wringer_origin_success

    def self.host_for(url)
      Addressable::URI.parse(url.to_s).host
    rescue Addressable::URI::InvalidURIError
      nil
    end
    private_class_method :host_for

    def initialize
      @dependencies = []
      @executions = []
      @assertions = []
    end

    def observe(document, primary:)
      if primary
        @primary = document
      elsif !@dependencies.include?(document)
        @dependencies.size < MAX_DEPENDENCIES ? @dependencies << document : @truncated = true
      end
    end

    # The runner supplies the actual expansion, not a later read of mutable
    # Sources or library records. This identifies the program that entered
    # evaluation, not completion, output validity or every runtime input.
    def record_execution(algorithm:, expansion:, contract:, source_id:, render_js:)
      if @executions.size >= MAX_EXECUTIONS
        @executions_truncated = true
        return
      end
      libraries = expansion.fetch(:evidence).map do |item|
        [item.fetch(:name), item.fetch(:revision), item.fetch(:sha256)]
      end.uniq.sort
      @executions << {
        "source_id" => source_id, "contract" => contract,
        "algorithm_digest" => Digest::SHA256.hexdigest(algorithm),
        "expanded_steps_digest" => Digest::SHA256.hexdigest(JSON.generate(expansion.fetch(:steps))),
        "library_revision_digest" => Digest::SHA256.hexdigest(JSON.generate(libraries)),
        "library_revision_count" => libraries.size,
        "requested_render_js" => render_js,
        "recorded_at" => Time.current.utc.iso8601(6)
      }.compact
    end

    def record_assertion(instruction:, step:, outcome:, code:, source_id:, document_fingerprint:, match_count: nil)
      if @assertions.size >= MAX_ASSERTIONS
        @assertions_truncated = true
        return
      end
      @assertions << { "instruction" => instruction, "step" => step, "outcome" => outcome,
        "predicate_digest" => Digest::SHA256.hexdigest(code), "source_id" => source_id,
        "document_fingerprint" => document_fingerprint, "match_count" => match_count }.compact
    end

    def opaque_dependencies!
      @opaque_dependencies = true
    end

    def snapshot(result:, recorded_at:)
      { "recorded_at" => recorded_at.utc.iso8601(6), "result" => result,
        "primary" => @primary, "dependencies" => @dependencies,
        "dependencies_incomplete" => (@truncated || @opaque_dependencies || false),
        "executions" => (@executions.map(&:dup) if @executions.any?),
        "executions_incomplete" => (true if @executions_truncated),
        "assertions" => (@assertions.map(&:dup) if @assertions.any?),
        "assertions_incomplete" => (true if @assertions_truncated) }.compact
    end
  end
end
