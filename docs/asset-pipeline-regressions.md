# Shared asset pipeline regression troubleshooting

## Scope and known incidents

Repeated HTML-controller failures during Phase II local QA (including December 15, 2026) have surfaced two error signatures at `app/views/layouts/application.html.erb:23`, the shared application stylesheet tag. Treat a cluster of identical errors as an asset-pipeline incident first, not as separate functional failures in every controller. Once asset rendering works, rerun the affected functional tests.

The current repository uses `sassc-rails` and Sprockets. The application stylesheet is declared in `app/assets/config/manifest.js` as `//= link application.css`. The file `app/assets/stylesheets/application.css` contains `require_tree .` and `require_self`. Consequently, newly introduced component CSS can break unrelated pages even when the component is never rendered.

## A. Mixed-unit Sass evaluation

Signature:

```text
ActionView::Template::Error: Internal Error: Incompatible units: 'px' and '%'.
```

A confirmed offending declaration in the portfolio map introduced in 8c8daabe:

```css
grid-template-columns: repeat(auto-fit, minmax(min(100%, 220px), 1fr));
```

Modern CSS can be valid in browsers but still fail when the installed SassC/LibSass pipeline evaluates native CSS math as Sass functions. Similar risks apply to mixed-unit `min()`, `max()`, `clamp()` and nested `calc()`. These functions are not categorically prohibited: use them only in forms demonstrated to compile through this application's actual pipeline.

Commit 6108651f replaced the offending declaration with a wrapping flex layout:

```css
.portfolio-map-nodes { display: flex; flex-wrap: wrap; gap: 8px; }
.portfolio-map-nodes > .portfolio-map-node {
  flex: 1 1 220px;
  max-width: 100%;
  box-sizing: border-box;
}
```

Prefer simple compatible flex/grid declarations, separate constraints or media queries where they meet the layout requirement. Do not remove responsive behavior merely to silence Sass. Verify the full shared bundle and the actual browser layout.

## B. Asset not declared to be precompiled

Signature:

```text
ActionView::Template::Error: Asset `application.css` was not declared to be precompiled in production.
Declare links to your assets in `app/assets/config/manifest.js`.
  //= link application.css
```

This error recurred after the mixed-unit correction during local test execution. Its exact cause in that run has not yet been established. The generic message mentions production even when the failing request is running in Rails test.

Do not assume the manifest is absent: the link was confirmed present at 6108651f. A real missing declaration, an unavailable or failing compiled asset, a dependency/manifest resolution issue or stale local cache state require different corrections. Inspect the earliest exception and reproduce before deciding which is responsible.

## Safe investigation and regression sequence

Run from the intended local worktree. Preserve the guarded test database and any local schema modifications. These diagnostics do not require a database migration or reset.

1. Confirm the checkout and relevant asset diffs:

   ```bash
   git status --short
   git log -1 --oneline
   git diff -- app/assets config/initializers/assets.rb
   cat app/assets/config/manifest.js
   grep -n 'require_' app/assets/stylesheets/application.css
   ```

   Inspect recently committed stylesheet changes too, even when the worktree is clean. Review the first compiler error and its cause/backtrace before counting downstream layout errors.

2. Run one actual HTML rendering test through the guarded runner:

   ```bash
   bash script/run_local_tests.sh -- test/controllers/health_dashboard_controller_test.rb
   ```

   This is an existing functional rendering smoke check, not a new standalone asset compilation test. Passing this check exercises the shared stylesheet link in the Rails test environment.

3. If the manifest is correct and a fresh test process still reports an asset error, inspect local generated asset-cache state. For the default worktree-local Sprockets cache, when it exists, stop local processes using it and move only that directory aside (preserving it for diagnosis):

   ```bash
   if [ -d tmp/cache/assets ]; then
     mv -- tmp/cache/assets "tmp/cache/assets.before-asset-check.$(date +%Y%m%d-%H%M%S)"
   fi
   bash script/run_local_tests.sh -- test/controllers/health_dashboard_controller_test.rb
   ```

   If the app uses a different configured cache path, inspect that configuration first; do not assume the default. Do not delete public compiled assets, change production configuration, bypass precompile checks, duplicate manifest links, or recreate any database to address this error. A successful cold-cache run supports a cache-state diagnosis but does not alone prove the original cause.

4. After the smoke check passes, run the affected focused tests and full guarded Rails suite. Check applicable browser views and JavaScript tests separately. A fresh server boot with the correct revision is necessary for local browser acceptance.

## Development rule

For every stylesheet or asset configuration change, check shared bundle rendering before broad functional regression. If a rendering smoke check fails, preserve the actual compiler error, correct the smallest relevant cause, and rerun from a fresh test process. Keep compilation verification separate from functional acceptance and never mark functional behavior as failed or passed solely from a shared layout compilation exception.

A dedicated automated asset compilation preflight remains a follow-up improvement; this document does not claim that it has been implemented or that the latest missing-precompile incident has been resolved.
