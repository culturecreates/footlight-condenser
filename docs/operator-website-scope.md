# Operator Website scope

Routine HTML portfolio views default to active operational Websites, using Health::PortfolioScope and the existing WebsiteIndexGroups classification (including explicit QA copies). Scheduling, monitorable flags and Distillator serving mode are independent. Direct Website, RDF identity and Source drilldowns remain available; an explicit Statements seedurl=all always applies the operational scope. Batch actions use the same operational scope as the listing.

The Websites dashboard has explicit Active, Inactive, Templates, Test / QA, and Complete inventory views. Inactive excludes templates/tests, which have their own views. Counts and activity follow the selected scope before other dashboard filters. Explicit transition retry/selection routes retain their historical access. JSON inventory endpoints retain their existing behavior; this is not a change to fetch, scheduling, reconciliation, or export admission.

Source copying and other configuration selectors may legitimately need templates and QA records; do not replace them indiscriminately. Incident history and digest population are separate from routine inventory browsing and require coordinated review with the weekly reporting work.
