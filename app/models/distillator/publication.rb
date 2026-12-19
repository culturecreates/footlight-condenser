# frozen_string_literal: true

module Distillator
  # One immutable payload identity, not a claim of successful Artsdata delivery.
  # The website and cycle can be retired without losing historical evidence.
  class Publication < ApplicationRecord
    self.table_name = "distillator_publications"
    MANIFEST_FILE = "publication-manifest.json".freeze
    CALLBACK_PURPOSE = :artsdata_publication_report

    belongs_to :website, optional: true
    belongs_to :refresh_cycle, class_name: "Distillator::RefreshCycle", optional: true
    has_many :messages, foreign_key: :publication_id, inverse_of: :publication

    validates :artifact, :version, :dataset_uri, :download_url, :sha256, presence: true

    def self.latest_for_websites(websites, as_of: Time.current)
      artifacts = websites.to_h { |site| [site.id, site.seedurl] }
      where(website_id: artifacts.keys, artifact: artifacts.values, created_at: ..as_of)
        .select("DISTINCT ON (website_id) distillator_publications.*")
        .order(:website_id, created_at: :desc, id: :desc).select { |row| artifacts[row.website_id] == row.artifact }.index_by(&:website_id)
    end

    def self.callback_publication(token, artifact)
      return unless token.is_a?(String) && token.present? && artifact.is_a?(String)

      publication = find_signed(token, purpose: CALLBACK_PURPOSE)
      publication if publication&.artifact == artifact && publication.submission_attempted_at.present?
    end

    def data_id
      dataset_uri.sub(/#Dataset\z/, "#DataId")
    end

    def callback_url(root_url)
      "#{root_url.to_s.delete_suffix('/')}/messages/webhook.json?#{{
        artifact: artifact, publication_token: signed_id(purpose: CALLBACK_PURPOSE)
      }.to_query}"
    end

    def manifest_url
      download_url.sub(%r{/[^/]+\z}, "/#{MANIFEST_FILE}")
    end

    def evidence
      { id: id, refresh_cycle_id: refresh_cycle_id, version: version, dataset_uri: dataset_uri,
        download_url: download_url, sha256: sha256, byte_size: byte_size, eligible_event_count: eligible_event_count,
        conversion_exclusion_count: conversion_exclusion_count, emitted_event_node_count: emitted_event_node_count,
        ineligible_root_count: Array(local_outcomes["ineligible_root_rdf_ids"]).size,
        prepared_at: created_at, stored_at: stored_at, submission_attempted_at: submission_attempted_at,
        submission_accepted_at: submission_accepted_at, submission_http_code: submission_http_code,
        registration_confirmed_at: registration_confirmed_at, failure_stage: failure_stage,
        manifest_url: manifest_stored_at ? manifest_url : nil, manifest_error: manifest_error }
    end
  end
end
