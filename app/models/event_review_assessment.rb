class EventReviewAssessment < ApplicationRecord
  belongs_to :website, optional: true
  belongs_to :statement, optional: true

  VERDICTS = {
    'faithful' => 'Faithful to the captured page',
    'supported_improvement' => 'Supported correction or enrichment',
    'source_defect' => 'Publisher content is missing or defective',
    'extraction_mismatch' => 'Extraction does not reflect the captured page',
    'exceptional_page' => 'Exceptional page needs a Source adjustment',
    'capture_defect' => 'Acquisition or capture is unsuitable',
    'expected_absence' => 'Expected absence; applicability checked',
    'transformation_defect' => 'Transformation changes or loses meaning',
    'entity_mismatch' => 'Linked entity is wrong or insufficiently supported',
    'unsupported_enrichment' => 'Added information is not supported',
    'inconclusive' => 'Insufficient evidence — keep for investigation'
  }.freeze
  POSITIVE = %w[faithful supported_improvement].freeze
  DIAGNOSES = %w[capture_defect publisher_defect expected_absence extraction_mismatch exceptional_layout transformation_defect entity_mismatch insufficient_evidence].freeze
  TRANSFORM_EFFECTS = %w[preserves_meaning adds_supported_information removes_irrelevant_material corrects_verified_deficiency unsupported_assumption loses_meaningful_information].freeze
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
