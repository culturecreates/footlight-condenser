class EventReviewAssessment < ApplicationRecord
  belongs_to :website, optional: true
  belongs_to :statement, optional: true

  VERDICTS = {
    'faithful' => 'Faithful to the captured page',
    'supported_improvement' => 'Supported correction or enrichment',
    'source_defect' => 'Publisher content is missing or defective',
    'extraction_mismatch' => 'Extraction does not reflect the captured page',
    'exceptional_page' => 'Exceptional page needs a Source adjustment',
    'inconclusive' => 'Insufficient evidence — keep for investigation'
  }.freeze
  POSITIVE = %w[faithful supported_improvement].freeze
  CAPTURES = {
    'not_verified' => 'Capture fidelity not independently verified',
    'consistent' => 'I checked the capture against publisher evidence',
    'suspect' => 'Capture may be incomplete or the wrong page'
  }.freeze
  validates :request_key, :input_digest, :evidence_version, presence: true
  validates :verdict, inclusion: { in: VERDICTS.keys }
  validates :capture_assessment, inclusion: { in: CAPTURES.keys }
  validates :reviewer, length: { in: 2..100 }
  validates :note, length: { in: 12..4000 }
  validates :reference, length: { maximum: 2000 }
end
