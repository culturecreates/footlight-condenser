module Webpages
  # Operator-only cleanup: delete Event webpages only when every HTML page
  # sharing that RDF identity on this website is older than the grace period.
  # This deliberately does not infer past status from missing Dates.
  class ArchivedEventCleanup
    def self.candidates(website:, cutoff: 1.day.ago, lock: false)
      scope = Webpage.event_pages.where(website_id: website.id).order(:id)
      scope = scope.lock if lock
      scope.to_a.group_by(&:rdf_uri).values
        .select do |pages|
          pages.first.rdf_uri.present? && pages.all? do |page|
            !page.resource_list_identity_pending? && page.archive_date.present? && page.archive_date < cutoff
          end
        end
        .flatten
    end

    def self.call(website:, cutoff: 1.day.ago)
      Webpage.transaction do
        pages = candidates(website: website, cutoff: cutoff, lock: true)
        pages.each(&:destroy!)
        { webpages: pages.size, resources: pages.map(&:rdf_uri).uniq.size }
      end
    end
  end
end
