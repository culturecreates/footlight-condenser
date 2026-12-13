# frozen_string_literal: true

module EventReviews
  # Records operator findings only: no Statement status/value/selection writes,
  # no identity changes, no refresh or publishing. Exact retries are idempotent.
  class Assess
    Conflict = Class.new(StandardError)
    MAX_TARGETS = 50

    def self.verifier = Rails.application.message_verifier('event_review_evidence')

    def self.token(evidence)
      verifier.generate({ 'website_id' => evidence.website.id, 'statement_id' => evidence.statement.id, 'version' => evidence.version },
        expires_in: 30.minutes, purpose: 'event_review_evidence')
    end

    def self.call(website:, statement_ids:, tokens:, request_key:, verdict:, reviewer:, note:, reference:, capture_assessment:, diagnoses: [], transformation_effect: nil)
      ids = Array(statement_ids).map { |value| Integer(value.to_s, 10) }.uniq.sort
      raise ArgumentError, 'Choose 1–50 inspected values' unless ids.size.between?(1, MAX_TARGETS)
      raise ArgumentError, 'Invalid request key' unless request_key.to_s.match?(EntityLinking::GooglePlaces::TOKEN)
      input = [ids, ids.map { |id| tokens[id.to_s] }, verdict, reviewer, note, reference, capture_assessment]
      causes = Array(diagnoses).reject(&:blank?).uniq.sort
      raise ArgumentError, 'Unknown diagnosis' unless causes.all? { |cause| EventReviewAssessment::DIAGNOSES.include?(cause) }
      raise ArgumentError, 'Unknown transformation effect' if transformation_effect.present? && !EventReviewAssessment::TRANSFORM_EFFECTS.include?(transformation_effect)
      context = {}
      context['diagnoses'] = causes if causes.any?
      context['transformation_effect'] = transformation_effect if transformation_effect.present?
      # Empty optional context keeps prior receipt digests/retries compatible.
      input << context if context.any?
      digest = Digest::SHA256.hexdigest(JSON.generate(input))
      EventReviewAssessment.transaction do
        website.lock!
        prior = EventReviewAssessment.where(request_key: request_key).order(:statement_id).to_a
        if prior.any?
          raise Conflict, 'Request key already belongs to a different assessment' unless prior.map(&:statement_id) == ids &&
            prior.all? { |row| row.website_id == website.id && row.input_digest == digest }
          next prior
        end
        rows = Statement.joins(:webpage).where(id: ids, webpages: { website_id: website.id }).order(:id).lock('FOR UPDATE OF statements').to_a
        raise Conflict, 'A selected Statement is no longer in this Website' unless rows.map(&:id) == ids
        evidence = rows.map do |row|
          row.source.lock!
          proof = verifier.verified(tokens[row.id.to_s], purpose: 'event_review_evidence')
          fresh = Evidence.new(row, website: website)
          raise Conflict, 'Evidence expired or changed. Compare the affected values again; nothing was saved.' unless
            proof && proof.values_at('website_id', 'statement_id', 'version') == [website.id, row.id, fresh.version]
          if EventReviewAssessment::POSITIVE.include?(verdict)
            raise Conflict, 'Successful local evidence and unambiguous selected ownership are required for a positive assessment' unless fresh.positive_eligible?
            raise ArgumentError, 'Record how capture fidelity was checked' unless capture_assessment == 'consistent' && reference.to_s.strip.length >= 8
            raise ArgumentError, 'Explain the evidence supporting the correction' if verdict == 'supported_improvement' && note.to_s.strip.length < 30
          end
          fresh
        end
        evidence.map do |item|
          EventReviewAssessment.create!(website: website, statement: item.statement, request_key: request_key, input_digest: digest,
            verdict: verdict, reviewer: reviewer.to_s.strip, note: note.to_s.strip, reference: reference.to_s.strip,
            capture_assessment: capture_assessment, evidence_version: item.version,
            evidence: context.any? ? item.snapshot.merge('review_context' => context) : item.snapshot)
        end
      end
    rescue ArgumentError, TypeError => error
      raise ArgumentError, error.message
    end
  end
end
