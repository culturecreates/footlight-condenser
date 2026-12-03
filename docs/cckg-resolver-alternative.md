# Preserved Cckg resolver alternative

The operator requested on December 2, 2026 that the current production Place
behavior remain authoritative and the alternative remain in its own small branch.
This branch parks only the three service files and their existing SelectionReason
tests from `feat/context-plumbing` at
`108cf25973889882b08b8096c3b8c0c36e3356e6`. Those files are copied byte for byte.

There is no helper delegation, endpoint/configuration change, import/export
change, or active Place-selection switch in this branch. The alternative is not
enabled by adding its class definitions. Its narrow diff is against the
consolidation rehearsal; it is not a proposal to merge its entire inherited stack
directly into production.

The preserved implementation uses exact-name, province/locality and score-fallback
strategies. Future integration must evaluate those against server-confirmed matches,
Search Exceptions, province/city collision cases and current abort/error contracts.
The three existing SelectionReason tests do not certify end-to-end reconciliation.

Original `feat/context-plumbing`, `feat/helper-cleanup` and `feat/website-context`
refs remain intact. Their additional helper delegation, endpoint/environment
plumbing and broader test changes are still preserved there; this narrow parking
branch does not justify retiring those refs or claiming that work integrated.
