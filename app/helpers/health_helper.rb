module HealthHelper
  def health_state_label(state)
    { "stop" => "Stop", "danger" => "Danger", "caution" => "Caution", "unverified" => "Unverified",
      "observed" => "Observed", "not_applicable" => "Not applicable" }.fetch(state.to_s, "Unverified")
  end

  def health_path_for(website, webpage = nil, **options)
    webpage ? webpage_health_path(webpage, **options) : website_health_path(website, **options)
  end
end
