# Opt-in DSL assertions and explicit absence

These additive instructions use the same accumulating production runner in
traced and ordinary execution. Existing algorithms are unchanged. No
schema, Source migration or publication rule change.

| Instruction | Behaviour |
| --- | --- |
| assert_xpath=NODE_SELECTOR | Requires at least one matching node; preserves accumulator. No match is DslAssertionFailed. Scalar XPath results are invalid. |
| assert_ruby=EXPRESSION | Requires literal true; false, nil and other values fail. Uses copies of normal array/JSON/URL locals; trusted Ruby is not sandboxed. Explicit abort is preserved. |
| absent_if_xpath=NODE_SELECTOR | If no nodes match, continue unchanged. If a node matches and accumulator is exactly [], stop successfully with []. If matched with any other accumulator, abort DslAbsenceConflict. |

Example (illustrative selectors; inspect the publisher first):

```
assert_xpath=//main[@class='event-details'];
xpath=//main//a[@class='venue']/text();
absent_if_xpath=//main[@class='event-details'][.//p[@class='venue-tbd']]
```

For a status or ticket link that legitimately does not exist, a publisher-specific
structural predicate can explicitly declare that absence:

```
assert_xpath=//main[@class='event-details'];
xpath=//main//a[@class='buy']/@href;
absent_if_xpath=//main[@class='event-details'][not(.//a[@class='buy'])]
```

This is an operator-authored claim about the observed document, not independent
proof of the publisher's intent. Select stable structure and independently
verify the selector on positive and negative cached examples. Prefer an
explicit publisher marker where available. A structure assertion alone never
authorizes an otherwise rejected blank. No match on the absence predicate
does not authorize a blank. Put it after extraction when possible to detect
contradictory values. The original optional-field/conditional VirtualLocation
corrections remain in force for existing algorithms.

Evidence is stored in bounded fetch_provenance assertions (instruction, step,
outcome, predicate digest, Source ID, document fingerprint, match count).
Successful explicit absence can authorize an existing empty-to-empty ordinary
Event Statement check even for Title/Dates/Location, provided the prior
non-manual/non-problem/empty-cache and successful primary acquisition gates
pass, no observed dependency failed, the assertion is not truncated and its
Source and document fingerprint agree with successful recorded acquisition.
No previously populated value can be erased by this exception. No ResourceList
exception, no change to existing initial extraction path, no publication
eligibility or Artsdata export gate changes. The saved review state remains
unchanged; missing requirements remain missing. This is not an automatic
decision to unpublish an Event or mark a failed cycle successful.

Trace uses the existing bounded probe display for assertion outcomes.
The Source editor describes the new steps. Source-level aggregation of
assertion evidence and richer Health applicability diagnostics are follow-up
work; this tranche does not implement them.

Test both positive and negative inputs locally before adapting production
Sources. Do not add assertions to ResourceList discovery to bypass its
completeness contract. No existing Sources modified by this change.
