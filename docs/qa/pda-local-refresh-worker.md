# Local PdA QA refresh — development worker wiring

The PdA QA copy at website id 587 is held in an existing development database.
Do not run `db:create`, `db:reset`, `db:schema:load`, or `script/run_local_tests.sh --reset`
against that database. The guarded `*_test` DB used for Rails tests is separate.

## Why a standalone worker failed

Development defaults to ActiveJob `:async` even though the application default
is `:sidekiq`. Launching Sidekiq without the development DB environment
causes Sidekiq's recurring batch-reconcile heartbeat to enqueue an Async job
inside its worker process, which then tries the default
`footlight-condenser_development` database. That is unrelated to the
publisher or the ResourceList import itself.

## Non-destructive preflight

Find the **existing** database and PostgreSQL instance used by the Rails web
process. The exact values are local; never infer them from the test runner's
`--db` or `--pgport`. For example, list names without modifying anything:

```sh
psql -lqt | grep -E 'footlight|condenser'
```

Set identical variables for both Rails server and worker, replacing placeholders
with the values already used by the working web server:

```sh
export RAILS_ENV=development
export FOOTLIGHT_CONDENSER_DB_DEV='EXISTING_DEVELOPMENT_DB_WITH_SITE_587'
export PGHOST='EXISTING_POSTGRES_HOST_OR_SOCKET'
export PGPORT='EXISTING_POSTGRES_PORT'
export CONDENSER_DEV_SIDEKIQ=1

# Read-only check. Do not proceed if it does not print the expected QA site.
bin/rails runner 'w = Website.find_by(id: 587); abort "Wrong DB/site" unless w&.seedurl == "placedesartstest-com"; puts [w.id, w.seedurl, ActiveJob::Base.queue_adapter.class.name].inspect'
```

The adapter must report Sidekiq. Restart web and worker after setting the
variables in both process environments. Use isolated local Redis configuration
if other applications or worktrees have Sidekiq jobs enqueued. Do not point a
local worker at a production/staging Redis queue.

```sh
# Shell A: Rails server, same exported variables
bin/rails server

# Shell B: Sidekiq, same exported variables
bundle exec sidekiq -q default
```

A successful preflight does not authorize live publisher discovery. Once the
combined integration tests and cache P0 tests pass, use the UI on
`/websites/587#resource-list-refresh` to queue **one** discovery. Observe
`awaiting_dates` and jobs rather than clicking Refresh repeatedly. Verify
the importer receipt, frozen capture, backlog and identity/Statement invariants
before merging. Do not use the PdA QA copy to publish or write staging/production.
