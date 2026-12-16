module RankingHelper
  def ranking_hint(projection, label: nil, css: nil)
    label ||= projection.label
    tag.span(label, class: ["website-metric-hint", css].compact.join(" "), tabindex: 0,
      title: projection.explanation, aria: { label: "#{label}. #{projection.explanation}" }, data: projection.data)
  end

  def ranking_business_link(website)
    client = website.business_client?
    label = "#{client ? 'C' : 'NC'} · BI #{website.business_importance}"
    explanation = "#{client ? 'Client' : 'Non-client'} (client_sites cohort); business importance #{website.business_importance} (0–99; 0 = unranked)."
    link_to label, edit_website_path(website, anchor: "website-business-importance"), title: explanation,
      aria: { label: "#{label}. #{explanation}" }
  end

  def ranking_business_hint(website)
    client = website.business_client?
    label = "#{client ? 'C' : 'NC'} · BI #{website.business_importance}"
    explanation = "#{client ? 'Client' : 'Non-client'} (client_sites cohort); business importance #{website.business_importance} (0–99; 0 = unranked)."
    tag.span(label, class: "website-metric-hint", tabindex: 0, title: explanation,
      aria: { label: explanation }, data: { business_client: client.to_s, business_importance: website.business_importance })
  end
end
