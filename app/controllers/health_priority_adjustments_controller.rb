class HealthPriorityAdjustmentsController < ApplicationController
  def update
    website = Website.find(params[:website_id])
    scope, code, adjustment, duration, reason = params.values_at(:finding_scope, :finding_code, :adjustment, :duration, :reason)
    return head :bad_request unless [scope, code, adjustment, duration].all? { |value| value.is_a?(String) } &&
      Health::PriorityAdjustments::SCOPES.include?(scope) && %w[-1 0 1].include?(adjustment) &&
      %w[day week manual].include?(duration) && (reason.nil? || (reason.is_a?(String) && reason.length <= 255))
    key = Health::PriorityAdjustments.key(scope, code)
    return head :unprocessable_entity if adjustment != "0" && current_count(website, scope, code) != 1
    now = Time.current
    expires = { "day" => now + 1.day, "week" => now + 1.week, "manual" => nil }.fetch(duration)
    website.with_lock do
      row = HealthPriorityAdjustment.find_or_initialize_by(website_id: website.id, finding_key: key)
      if adjustment == "0"
        row.destroy! if row.persisted?
      else
        row.update!(adjustment: adjustment.to_i, expires_at: expires, reason: reason.to_s.strip.presence)
      end
    end
    location = scope == "health" ? website_health_path(website) : health_dashboard_path(tab: "ranks", cohort: "all", website_id: website.id)
    redirect_to location, status: :see_other, notice: "Intervention priority updated. Technical evidence and publication rules are unchanged."
  rescue ArgumentError
    head :bad_request
  end

  private

  def current_count(website, scope, code)
    case scope
    when "health"
      Array(Health::Assessment.routine(website: website)[:operational_issues]).count { |row| row[:code].to_s == code }
    when "portfolio"
      Health::PortfolioOperations.call(websites: [website])[:findings].count { |row| row[:code].to_s == code }
    when "central"
      Health::CentralActionRanks.capture([website])[:actions].fetch(website.id, []).count do |action|
        action.code.to_s == code && action.priority.in?(%i[p0 p1 p2])
      end
    end
  end
end
