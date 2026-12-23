class Webpage < ApplicationRecord
  PUBLIC_SOURCE_URL_SQL = "(webpages.url LIKE 'http://%' OR webpages.url LIKE 'https://%')".freeze
  PUBLISHABLE_STATUSES = %w[ok updated].freeze
  PUBLISHABLE_REQUIRED_PROPERTY_LABELS = %w[Title Location Dates].freeze

  belongs_to :rdfs_class
  belongs_to :website
  belongs_to :discovery_target_website, class_name: "Website", optional: true
  validate :validate_discovery_target
  validate :validate_registered_virtual_root_identity, if: :virtual_root_identity_changed?
  belongs_to :jsonld_output, optional: true
  has_many :statements, dependent: :destroy
  has_many :resource_list_historical_checks, dependent: :delete_all
  belongs_to :virtual_replaced_by, class_name: "Webpage", optional: true
  scope :not_superseded, -> { where(virtual_replaced_by_id: nil) }
  scope :resolved_identity, -> { not_superseded.where(resource_list_identity_pending: false, virtual_canonical_identity_pending: false) }
  validate :validate_active_virtual_identity, if: :virtual_member_identity_changed?
  scope :public_source_urls, -> { where(PUBLIC_SOURCE_URL_SQL) }
  scope :internal_uris, -> { where.not(id: public_source_urls.select(:id)) }
  scope :active, ->(at = Time.zone.now) { where("archive_date IS NULL OR archive_date > ?", at) }
  scope :archived, ->(at = Time.zone.now) { where("archive_date <= ?", at) }
  scope :publishable, -> { where(id: publishable_relation.select(:id)) }
  scope :publishable_event_pages, -> { active.publishable }
  scope :not_publishable, -> { where.not(id: publishable.select(:id)) }
  scope :transition_candidates, -> { order(:archive_date, :id) }
  scope :event_pages, -> { joins(:rdfs_class).where(rdfs_classes: { name: "Event" }) }
  # Archive-date horizon for operator views and routine jobs. Missing Dates
  # alone never establish historical status; no rows are deleted by this scope.
  scope :old_event_pages, ->(at = Time.current) { event_pages.where("webpages.archive_date <= ?", at) }
  scope :without_old_event_pages, ->(at = Time.current) { where.not(id: old_event_pages(at).select(:id)) }
  scope :public_publishable_events, -> { event_pages.public_source_urls.publishable }
  scope :pages_of_publishable_events, -> { Events::ResourcePublishability.new(event_pages).publishable_pages }
  scope :without_reviewed_transition_exclusions, -> {
    reviewed = Distillator::TransitionExclusion.active
      .where("distillator_transition_exclusions.website_id = webpages.website_id AND distillator_transition_exclusions.url = webpages.url")
    where.not(reviewed.arel.exists)
  }
  validates :url, uniqueness: { scope: :website_id }
  validates :rdf_uri, presence: true

  def archived_event?
    rdfs_class&.name == "Event" && archive_date.present? && archive_date <= Time.current
  end

  # for pagination
  self.per_page = 18

  after_initialize :init

  before_save :prevent_distant_archive_dates

  def validate_discovery_target
    return if discovery_target_website_id.nil?
    return if rdfs_class&.name == "ResourceList" && discovery_target_website && discovery_target_website_id != website_id

    errors.add(:discovery_target_website, "must be another website and can only be set on a ResourceList")
  end

  def virtual_root_identity_changed?
    persisted? && (will_save_change_to_website_id? || will_save_change_to_url? ||
      will_save_change_to_rdfs_class_id? || will_save_change_to_discovery_target_website_id?)
  end

  def validate_registered_virtual_root_identity
    collection = Distillator::VirtualDocumentCollection.find_by(resource_list_id: id)
    return unless collection && !collection.root_matches?(self)

    errors.add(:base, "A registered JSON collection must retain its ResourceList URL, Website, class and discovery target")
  end

  def virtual_member_identity_changed?
    persisted? && (will_save_change_to_url? || will_save_change_to_rdf_uri? || will_save_change_to_website_id? ||
      will_save_change_to_rdfs_class_id? || will_save_change_to_language? || will_save_change_to_resource_list_identity_pending? || will_save_change_to_virtual_canonical_identity_pending?)
  end

  def validate_active_virtual_identity
    binding = Distillator::VirtualEventIdentity.where(webpage_id: id).where.not(activated_at: nil).first
    return unless binding
    if website_id != binding.website_id || rdf_uri != binding.rdf_uri ||
        url != Distillator::VirtualDocumentInput.url_for(binding.collection, binding.record_id) ||
        rdfs_class&.name != "Event" || language != binding.collection.resource_list.language || resource_list_identity_pending? || virtual_canonical_identity_pending?
      errors.add(:base, "An activated virtual Event must retain its established identity")
    end
  end

  def init
    self.archive_date ||= Time.zone.now.next_year
  end

  def prevent_distant_archive_dates
    if self.archive_date < Time.zone.now - 10.years ||
       self.archive_date > Time.zone.now + 10.years
      self.archive_date = Time.zone.now.next_year
    end
  end

  def self.public_source_url_sql
    PUBLIC_SOURCE_URL_SQL
  end

  def self.publishable_relation
    title_statement_webpage_ids = publishable_statement_webpage_ids_for("Title")
    location_statement_webpage_ids = publishable_statement_webpage_ids_for("Location")
    dates_statement_webpage_ids = publishable_statement_webpage_ids_for("Dates")
      .where("LENGTH(COALESCE(statements.cache, '')) > 3")

    event_pages.resolved_identity
      .where(id: title_statement_webpage_ids)
      .where(id: location_statement_webpage_ids)
      .where(id: dates_statement_webpage_ids)
  end

  def self.publishable_required_property_labels
    PUBLISHABLE_REQUIRED_PROPERTY_LABELS
  end

  def self.publishable_statement_webpage_ids_for(property_label)
    event_class_ids = RdfsClass.where(name: "Event").select(:id)

    Statement.joins(source: :property)
             .where(status: PUBLISHABLE_STATUSES)
             .where(sources: { selected: true })
             .where(properties: { label: property_label, rdfs_class_id: event_class_ids })
             .select(:webpage_id)
  end
end
