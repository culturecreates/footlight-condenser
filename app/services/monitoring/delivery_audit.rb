# frozen_string_literal: true

module Monitoring
  # Shared deadline assessment; persistent incidents only for configured sites.
  module DeliveryAudit
    KIND = Health::DeliveryExpectation::CODE

    def self.call(now: Time.current)
      sites = Website.where(monitorable: true).to_a
      observations = Health::DeliveryExpectation.for_websites(sites, as_of: now)
      sites.each do |site|
        observe(site, observations.fetch(site.id), now)
      rescue StandardError => error
        Rails.logger.error(event: "monitoring.delivery_site_audit_failed", website_id: site.id, error_class: error.class.name)
      end
    rescue StandardError => error
      Rails.logger.error(event: "monitoring.delivery_audit_failed", error_class: error.class.name)
      nil
    end

    def self.observe(site, delivery, now)
      key = Digest::SHA256.hexdigest("#{KIND}:#{site.id}")
      if delivery[:state] == "overdue"
        issue = MonitoringIssue.create_or_find_by!(fingerprint: key) do |row|
          row.assign_attributes(kind: KIND, seedurl: site.seedurl, website_name: site.name, message: delivery[:summary],
            first_seen_at: now, last_seen_at: now, occurrences: 0)
        end
        issue.with_lock do
          next if issue.occurrences.positive? && now <= (issue.resolved_at || issue.last_seen_at)
          issue.update!(seedurl: site.seedurl, website_name: site.name, message: delivery[:summary],
            first_seen_at: issue.resolved_at? ? now : issue.first_seen_at, last_seen_at: now,
            occurrences: issue.resolved_at? ? 1 : issue.occurrences + 1, resolved_at: nil, evidence: delivery)
        end
      elsif delivery[:state] == "acknowledged" || delivery[:state].in?(%w[suspended not_scheduled not_applicable])
        issue = MonitoringIssue.open_issues.find_by(fingerprint: key)
        return unless issue
        issue.with_lock do
          next if issue.resolved_at? || now < issue.last_seen_at
          if delivery[:state] == "acknowledged" && issue.evidence["scheduled_at"].present?
            next if delivery[:last_successful_import_at] < Time.iso8601(issue.evidence.fetch("scheduled_at"))
          end
          # A removed Staging expectation is not a recovered delivery. Do not
          # close a historical production incident simply because a copy is in QA.
          next if delivery[:state] == "not_applicable" && issue.evidence["expectation_mode"] != "staging_check"
          reason = case delivery[:state]
          when "acknowledged" then "acknowledgement_received"
          when "not_applicable" then "expectation_removed"
          else "obligation_suspended"
          end
          issue.update!(resolved_at: now, evidence: issue.evidence.merge("closure_reason" => reason,
            "closure_observation" => delivery))
        end
      end
    end
    private_class_method :observe
  end
end
