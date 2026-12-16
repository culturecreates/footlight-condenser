# Operator navigation

Phase II closes with a read-only navigation refactor. The registry in
`app/helpers/navigation_helper.rb` defines global workspaces, section tabs and
Website-context destinations. The authenticated `/sitemap` uses the same registry
and offers a Website picker. It is an operator sitemap, not a list of every
Rails API, POST action or record-level route.

- Global sidebar: Websites, Health, Monitoring, Data, Transition, System,
  Configuration, Sitemap.
- Global Health: Operational risk, Ranks, Maps, Audits, Artsdata validation,
  Comprehensive reports. Existing Health cohort defaults are preserved.
- Website context: retain direct Webpages, Sources, Statements and Console links;
  Health, Events and Operations group contextual destinations.
- Existing page-level workflow actions remain on their scoped pages; the
  sitemap does not trigger refresh, export, pairing or destructive work.
- System opens the Condenser cache workspace. Its Job queue link opens Sidekiq in a separate browser tab; external Console retains its own application shell.
- Monitoring and Transition settings belong to their respective workspaces. DSL trace, Connections and Appearance belong to Configuration. The existing Options URLs and form actions remain unchanged; the section tabs replace the former nested Options tabs.
- The sidebar collapses to icons. The browser stores collapse preference, plus
  a separate color or local raster image per theme under Configuration /
  Appearance. No server upload or database change is involved.

Browser acceptance: check navigation across all global sections, Health
Ranks/Maps/Audits, Website context and scoped links, mobile wrapping, expanded
and collapsed sidebar with wide tables and source editor, all themes, and
independent page/sidebar backgrounds across reload. Run Rails regression and
JavaScript tests before staging.
