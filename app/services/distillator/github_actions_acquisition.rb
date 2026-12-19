# frozen_string_literal: true

require "net/http"
require "json"
require "uri"

module Distillator
  # Explicit invocation only. No scheduler, callback or automatic publication.
  # The caller must retain the dispatch handle and use a trusted artifact
  # collector; never derive the expected run identity from a result document.
  class GithubActionsAcquisition
    Error = Class.new(StandardError)
    API_VERSION = "2026-03-10"
    MAX_RESPONSE = 2 * 1024 * 1024
    MAX_PAYLOAD = 32 * 1024 * 1024
    Handle = Struct.new(:cycle_id, :repository, :workflow_id, :ref, :run_id, keyword_init: true)

    def initialize(repository:, workflow_id:, ref:, token:)
      unless repository.is_a?(String) && repository.match?(/\A[a-zA-Z0-9_-]+\/[a-zA-Z0-9_.-]+\z/) &&
          !repository.split("/").any? { |part| %w[. ..].include?(part) } &&
          workflow_id.is_a?(Integer) && workflow_id.positive? &&
          ref.is_a?(String) && !ref.empty? && token.is_a?(String) && !token.empty?
        raise Error, "Invalid GitHub acquisition configuration"
      end
      @repository, @workflow_id, @ref, @token = repository.dup.freeze, workflow_id, ref.dup.freeze, token
    end

    # Do not automatically retry a POST with an uncertain outcome.
    def dispatch!(cycle:, inputs: {})
      ensure_cycle!(cycle)
      raise Error, "Invalid workflow inputs" unless inputs.is_a?(Hash) && inputs.keys.all? { |key| key.is_a?(String) }
      body = { ref: @ref, inputs: inputs.merge("refresh_cycle_id" => cycle.id.to_s) }
      response = request("/actions/workflows/#{@workflow_id}/dispatches", body: body)
      run_id = response["workflow_run_id"]
      raise Error, "Dispatch did not identify a run; inspect GitHub before retrying" unless positive_integer?(run_id)
      Handle.new(cycle_id: cycle.id, repository: @repository, workflow_id: @workflow_id, ref: @ref, run_id: run_id).freeze
    end

    def observe!(handle)
      check_handle!(handle)
      run = request("/actions/runs/#{handle.run_id}")
      unless run["id"] == handle.run_id && run["workflow_id"] == @workflow_id &&
          run["event"] == "workflow_dispatch" && run.dig("repository", "full_name").to_s.casecmp?(@repository) &&
          run["head_branch"] == @ref && positive_integer?(run["run_attempt"])
        raise Error, "Workflow run identity mismatch"
      end
      { run_id: run["id"], attempt: run["run_attempt"], status: run["status"], conclusion: run["conclusion"],
        head_sha: run["head_sha"] }
    end

    # Artifact names are attempt-specific. Do not use a prior attempt's result.
    # Fail closed when the first page is incomplete instead of guessing.
    def artifact!(handle, attempt:)
      check_handle!(handle)
      raise Error, "Invalid run attempt" unless positive_integer?(attempt)
      name = "distillator-result-#{handle.run_id}-#{attempt}"
      response = request("/actions/runs/#{handle.run_id}/artifacts?per_page=100")
      rows = response["artifacts"]
      unless rows.is_a?(Array) && response["total_count"] == rows.size && rows.all? { |row| row.is_a?(Hash) }
        raise Error, "Incomplete artifact inventory"
      end
      candidates = rows.select { |row| row["name"] == name }
      raise Error, "Missing or ambiguous acquisition artifact" unless candidates.size == 1
      artifact = candidates.first
      unless artifact["expired"] == false && positive_integer?(artifact["id"]) &&
          positive_integer?(artifact["size_in_bytes"]) && artifact["size_in_bytes"] <= MAX_PAYLOAD
        raise Error, "Unavailable or oversized acquisition artifact"
      end
      { id: artifact["id"], name: name, size_in_bytes: artifact["size_in_bytes"], digest: artifact["digest"] }
    end

    # The collector must supply a Hash of filename => bytes from the exact
    # authenticated artifact selected above, not files supplied by a browser.
    # Default collector authenticates the archive download and verifies its digest.
    def collect!(cycle:, handle:, collector: nil)
      ensure_cycle!(cycle)
      check_handle!(handle)
      raise Error, "Cycle identity mismatch" unless handle.cycle_id == cycle.id
      run = observe!(handle)
      raise Error, "Workflow is not complete" unless run[:status] == "completed"
      raise Error, "Workflow did not succeed" unless run[:conclusion] == "success"
      artifact = artifact!(handle, attempt: run[:attempt])
      collector ||= GithubArtifactCollector.new(repository: @repository, token: @token)
      files = collector.call(artifact)
      unless files.is_a?(Hash) && files.size <= 10 && files.values.all? { |value| value.is_a?(String) } &&
          files.values.sum(&:bytesize) <= MAX_PAYLOAD
        raise Error, "Invalid artifact contents"
      end
      manifest = files["result.json"]
      raise Error, "Missing or oversized result manifest" unless manifest.is_a?(String) && manifest.bytesize <= MAX_RESPONSE
      document = JSON.parse(manifest)
      execution_id = "#{handle.run_id}:#{run[:attempt]}"
      AcquisitionResult.new(document, refresh_cycle_id: cycle.id, provider: "github_actions", execution_id: execution_id)
      raise Error, "Successful workflow reported failed acquisition" if document["status"] == "failed"
      payload = document.fetch("payload")
      bytes = files[payload.fetch("file")]
      raise Error, "Missing acquisition payload" unless bytes.is_a?(String)
      # A rerun during collection cannot certify the earlier attempt as current.
      raise Error, "Workflow changed during collection" unless observe!(handle) == run
      AcquisitionReceipt.record!(cycle: cycle, provider: "github_actions", execution_id: execution_id,
        document: document, payload_bytes: bytes)
    rescue JSON::ParserError
      raise Error, "Invalid acquisition manifest JSON"
    end

    private

    def positive_integer?(value)
      value.is_a?(Integer) && value.positive?
    end

    def ensure_cycle!(cycle)
      unless cycle.persisted? && cycle.refresh_only? && cycle.status != "cancelled"
        raise Error, "External experiment requires a retained refresh-only cycle"
      end
    end

    def check_handle!(handle)
      unless handle.is_a?(Handle) && handle.repository == @repository && handle.workflow_id == @workflow_id &&
          handle.ref == @ref && positive_integer?(handle.run_id) && positive_integer?(handle.cycle_id)
        raise Error, "Invalid dispatch handle"
      end
    end

    def request(path, body: nil)
      uri = URI("https://api.github.com/repos/#{@repository}#{path}")
      req = body ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{@token}"
      req["Accept"] = "application/vnd.github+json"
      req["X-GitHub-Api-Version"] = API_VERSION
      if body
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(body)
      end
      raw = +""
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20, max_retries: 0) do |http|
        http.request(req) do |response|
          raise Error, "GitHub HTTP #{response.code}; no automatic retry" unless response.code == "200"
          response.read_body do |chunk|
            raise Error, "GitHub response too large" if raw.bytesize + chunk.bytesize > MAX_RESPONSE
            raw << chunk
          end
        end
      end
      data = JSON.parse(raw)
      raise Error, "Invalid GitHub response" unless data.is_a?(Hash)
      data
    rescue JSON::ParserError, IOError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => error
      raise Error, "GitHub request failed (#{error.class}); inspect outcome before retrying"
    end
  end
end
