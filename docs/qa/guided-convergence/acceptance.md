# Guided Review convergence acceptance

Engineering acceptance **PASS** at `666ce4a58a982fedb9f0e07c11ca50b4969e3576`. This is a stable candidate for the subsequent automated acceptance against refreshed client data; that audit is intentionally not part of Phase 1.

- Guarded full Rails: **3,953 tests / 25,824 assertions**, 0 failures/errors, 1 existing extraction-drift sentinel skip; seed 42199; 347.956555 s.
- JavaScript: **103 passed**, 0 failures/skips.
- Focused Rails: **32 tests / 171 assertions**, 0 failures/errors/skips; final full suite covers the implementation checkpoint.
- Actual Chromium 158 native UI: four controlled cases passed—ordinary; bilingual with 26 performances, duplicate/exceptional time and protected manual values; missing Dates with retained failed Price; authenticated three-document provenance. Quick mode retains five groups; full mode exposes ten. Additional inputs never inherit main-page selectors or private provenance. Transport was simulated; this is not an extension permission-prompt or live publisher test.
- Before/after fingerprints of Website, Webpage, Source, Statement, Distillator cache and assessment tables match exactly. **Zero assessment writes**. All data is isolated synthetic fixture data; no real-data preservation replay is claimed.

The first UI run used stale generated JavaScript and failed the strict private-provenance assertion. Assets were rebuilt from the qualifying source, the assertion retained, and the portable driver reran all cases with an explicit 26-performance/raw-value check. The failed report is retained separately. Compiled asset digests and source fingerprints are in the machine report.

See [retained capabilities and retirement matrix](../../guided-review-convergence.md). Guided Review is the principal human interface. Comparison/statistical screening feeds it through Website-owned identity links and remains available. The old cached/offline visual view and Trace retain unique capabilities and are not removed. No assessment model replacement, persistent flags, auto-review, cross-client browser audit, scheduling, operational-policy, publication or refresh-orchestration changes were made.

## Reproduction

Use the existing runtime and a matching disposable regression database:

```sh
bash script/run_local_tests.sh --db footlight_condenser_guided_review_test --pghost 127.0.0.1 --pgport 5548 -- test/services/guided_reviews test/controllers/guided_reviews_controller_test.rb test/controllers/guided_reviews_authentication_test.rb test/services/event_reviews/primary_content_test.rb
bash script/run_local_tests.sh --db footlight_condenser_guided_review_test --pghost 127.0.0.1 --pgport 5548 --
node --test test/javascript/*test.mjs
node_modules/.bin/esbuild app/javascript/*.* --bundle --sourcemap --format=esm --outdir=app/assets/builds --public-path=/assets
```

For the controlled UI only, prepare a **separate new disposable** `footlight_condenser_event_review_ui_test` with the matching schema. Never restore/reset an existing operational or evidence database. Set test environment and loopback PostgreSQL settings, and pin `REVIEW_SOURCE`/`REVIEW_TREE` to the clean checkout. Then:

```sh
bin/rails runner script/guided_review_convergence/seed_fixture.rb > /tmp/guided-fixture.json
PGOPTIONS='-c default_transaction_read_only=on' bundle exec ruby script/event_review/fixture_server.rb
# In the same execution/network environment, another terminal:
GUIDED_FIXTURE=/tmp/guided-fixture.json GUIDED_REPORT=/tmp/guided-browser.json QA_CHROMIUM_MODULE=/path/to/installed/chromium/module.js node script/guided_review_convergence/browser_checks.mjs
GUIDED_FIXTURE=/tmp/guided-fixture.json PGOPTIONS='-c default_transaction_read_only=on' bin/rails runner script/guided_review_convergence/verify_fixture.rb
```

`BROWSER_EXECUTABLE` is an alternative to `QA_CHROMIUM_MODULE`. The fixture server admits only the named disposable test database and denies external server connections. Browser requests are confined to loopback; fixture raster bytes satisfy image requests. No publisher is fetched and no screenshot is stored. Stop the fixture server afterward. An execution environment with isolated command namespaces must keep PostgreSQL, Puma and browser in the same command environment.

Unknown execution-stage bindings remain supplementary, and strict redirects/consent/unavailable content can require manual continuation. Numeric-only fields need established selectors or operator inspection. Arbitrary structured offer semantics, exact live capture fidelity and same-URL late publisher mutations are not certified. Refreshed-client accuracy and human review efficiency remain future acceptance obligations, rather than being inferred from green automated tests. Keep PR #76 draft; no merge/deployment.
