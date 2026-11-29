# frozen_string_literal: true

require "digest"
require "json"
require "uri"

module ResourceLists
  # Review metadata only: never runs AddWebpages, refresh, or graph updates.
  # The caller must supply an exact snapshot fingerprint. An append-only
  # decision supersedes earlier decisions for the same EN URL.
  class PairingReview
    Invalid = Class.new(StandardError)
    ACTIONS = %w[pair unpair automatic].freeze

    def self.inventory_digest(audit)
      entries = Array(audit.sources).map do |source|
        [source.fetch(:id), source.fetch(:language), source[:page_url], source[:valid],
          source[:refreshed_at]&.iso8601(6), source.fetch(:cards).map { |c| [c[:url], c[:key]] }]
      end
      Digest::SHA256.hexdigest(JSON.generate(entries))
    end

    def self.call(website:, en_url:, fr_url: nil, action:, reviewer:, note: nil, expected_digest:)
      new(website: website, en_url: en_url, fr_url: fr_url, action: action, reviewer: reviewer,
        note: note, expected_digest: expected_digest).call
    end

    def initialize(website:, en_url:, fr_url:, action:, reviewer:, note:, expected_digest:)
      @website, @en_url, @fr_url = website, en_url.to_s.strip, fr_url.to_s.strip
      @action, @reviewer, @note = action.to_s, reviewer.to_s.strip, note.to_s.strip
      @expected_digest = expected_digest.to_s
    end

    def call
      raise Invalid, "Website is not persisted" unless @website&.persisted?
      raise Invalid, "Unsupported review action" unless ACTIONS.include?(@action)
      raise Invalid, "Reviewer is required (maximum 120 characters)" unless @reviewer.present? && @reviewer.length <= 120
      raise Invalid, "Review note is too long" if @note.length > 1000
      raise Invalid, "Pairing snapshot token is required" unless @expected_digest.match?(/\A[0-9a-f]{64}\z/)
      raise Invalid, "EN URL is not a valid absolute HTTP URL" unless valid_url?(@en_url)
      if @action == "pair"
        raise Invalid, "FR counterpart must be a valid absolute HTTP URL" unless valid_url?(@fr_url)
        raise Invalid, "A URL cannot pair with itself" if @en_url == @fr_url
      elsif @fr_url.present?
        raise Invalid, "This action must not specify an FR counterpart"
      end

      @website.with_lock do
        audit = ResourceLists::StoredPairingAudit.call(website: @website)
        raise Invalid, "Both selected EN and FR lists are required for review" unless audit.natural &&
          audit.natural.status == "comparison_ready" && audit.sources.all? { |source| source[:valid] }
        digest = self.class.inventory_digest(audit)
        raise Invalid, "Selected ResourceLists changed. Reload Check pairing and review again" unless
          digest == @expected_digest

        urls = audit.sources.group_by { |source| source[:language] }.transform_values do |sources|
          sources.flat_map { |source| source.fetch(:cards).map { |card| card.fetch(:url) } }.uniq
        end
        raise Invalid, "EN URL is not in this website's current selected EN inventory" unless urls.fetch("en", []).include?(@en_url)
        if @action == "pair"
          raise Invalid, "FR URL is not in this website's current selected FR inventory" unless urls.fetch("fr", []).include?(@fr_url)
        end

        current = PairingReviewDecision.latest_for(@website)
        current.delete(@en_url)
        if @action == "pair"
          occupant = current.values.find { |decision| decision.action == "pair" && decision.fr_url == @fr_url }
          raise Invalid, "FR counterpart is already reviewed for another EN URL" if occupant

          # A review must not reinterpret contradictory persisted graph identity
          # as a completed correction. Require a separate reviewed migration.
          pages = @website.webpages.event_pages.where(url: [@en_url, @fr_url]).pluck(:url, :rdf_uri).to_h
          if pages[@en_url].present? && pages[@fr_url].present? && pages[@en_url] != pages[@fr_url]
            raise Invalid, "Existing EN/FR RDF identities conflict. Review migration impact before pairing"
          end
        end

        PairingReviewDecision.create!(website: @website, en_url: @en_url,
          fr_url: @action == "pair" ? @fr_url : nil, action: @action, reviewer: @reviewer,
          note: @note.presence, inventory_digest: digest)
      end
    end

    private

    def valid_url?(text)
      uri = URI.parse(text)
      %w[http https].include?(uri.scheme) && uri.host.present? &&
        uri.userinfo.nil? && uri.fragment.nil? && uri.to_s == text
    rescue URI::InvalidURIError
      false
    end
  end
end
