# README

**New to Condenser or reviewing the changes since the production baseline?** Start with the [developer handoff and change map](docs/DEVELOPER_HANDOFF.md), which links the current migration, DSL, scheduling, monitoring, deployment and test documentation. Git branch state does not itself establish the deployed production SHA.

Footlight Condenser Server used with Footlight **Wringer Server**, Footlight **Code Snippet Server**, and Footlight **Console Servers** (multiple skins)

Distillator migration fetch modes, replay behavior, refresh UI guarding, and rollback notes are documented in [docs/distillator_migration.md](docs/distillator_migration.md).

For coding agents: start with [AGENTS.md](AGENTS.md); select only relevant background material through the [documentation map](docs/README.md).


# Local Development

## Consistent local PostgreSQL database selection

Use `bin/condenser` instead of repeating database connection flags for every
Rails command. The launcher does **not** create, clone, reset, or restore databases.
It always selects an explicitly named database and ignores inherited
`DATABASE_URL` / `TEST_DATABASE_URL` values that could redirect Rails elsewhere.

Optional one-time local config (ignored by Git):

```bash
cat > .condenser.local <<'EOF'
CONDENSER_DB=footlight_condenser_dansedanse_qa
CONDENSER_PGHOST=/var/run/postgresql
CONDENSER_PGPORT=5433
EOF
```

Then all these commands use the same configured database:

```bash
bin/condenser server -p 3000
bin/condenser runner 'puts ActiveRecord::Base.connection.current_database'
bin/condenser console
bin/condenser db:migrate:status
bin/condenser list-dbs
```

Choose **any existing local database** per invocation, without changing the defaults:

```bash
bin/condenser --db footlight_condenser_staging_work runner 'puts Website.count'
bin/condenser --db footlight_condenser_staging_work db:migrate:status
```

A restored staging **dataset** normally runs under `RAILS_ENV=development`
unless intentionally testing Rails' separate `test` behavior. Do **not**
run Rails tests on a preserved staging snapshot: tests may clear or load fixtures.
For a disposable test database, specify both `--rails-env test` and a database
name ending in `_test`:

```bash
bin/condenser --db footlight_condenser_keyed_qa_test --rails-env test test test/models/website_test.rb
```

`script/run_keyed_qa_tests.sh` remains the **separate, deliberately guarded**
test-bootstrap workflow for PR #14; it delegates its Rails calls to
`bin/condenser`, and only its explicit `--reset` can drop/recreate the
dedicated disposable test database. Neither command automatically creates a
different database for each test.

## Local Footlight tmux stack

Source `script/footlight-dev-shell.sh` from one Condenser checkout in
`~/.bashrc`. After updating the helper, source the updated version again.
From any Condenser Git checkout (or a subdirectory), `flup`, `cui`,
`flrestart` and `flstop` use that checkout's `.condenser.local`.
Outside Condenser, the sourced helper's repository is the fallback.
An explicit `FOOTLIGHT_CONDENSER_ROOT` overrides both.

A tmux session is bound to its original checkout; starting another checkout
with the same session name refuses to attach rather than silently switching
databases or code. Stop the first stack from its own checkout before launching
another if the configured service ports overlap. The helper does not assign
alternate ports or create databases.

For development-only Artsdata reconciliation, optionally add this to the
gitignored `.condenser.local`:

```bash
export CONDENSER_ARTSDATA_RECON_URL=https://api.artsdata.ca/recon
```

Restart the Condenser server and Sidekiq after their current work completes.
This redirects only reconciliation lookups (read-only GET requests); it does
not change Databus, export, Place matching, or publication policies. Unset the
variable to restore the localhost:3003 default. A complete HTTPS URL or a
loopback HTTP URL is required, without credentials, query or fragment. Test
and production ignore this override, including when inherited from the shell.

Shell-only regression checks (no real services or databases):

```bash
bash script/test_footlight_dev_shell.sh
```

To setup for local development clone this repo.

> `yarn intalll`
> `yarn build`

# Tests

When switching branches with different schemas on local PostgreSQL, use the
[branch-isolated test runner](docs/local_test_runner.md). It refuses stale
databases without letting Rails automatically purge them:

```bash
bash script/run_local_tests.sh --status
# First initialization of this branch's disposable test DB only:
bash script/run_local_tests.sh --reset -- test/services/distillator/fresh_wringer_snapshot_test.rb
# Subsequent runs, without a reset:
bash script/run_local_tests.sh -- test/services/distillator/fresh_wringer_snapshot_test.rb
bash script/run_local_tests.sh
```

Each branch gets a stable, separate database name. `--reset` deletes that database;
it never means repair an existing staging snapshot. Read the printed database
name before using it. The traditional commands below retain Rails' automatic
schema preparation and should not target a database shared across branches.

## Fast Distillator/Wringer unit preflight

Use this while working on the Distillator/Wringer replacement seam:

```bash
DISABLE_SPRING=1 bin/rails test:distillator_fast
```

This command runs fast unit tests only. It intentionally excludes VCR-backed scrape integration tests and full export/graph coverage.

For recorded scrape behavior:

```bash
DISABLE_SPRING=1 bundle exec rails test test/integration/statements_helper_scrape_integration_test.rb
```

Before merging release-sensitive changes, run:

```bash
DISABLE_SPRING=1 bin/rails test
```

Optional slow-test reporting:

```bash
REPORT_SLOW_TESTS=1 SLOW_TEST_THRESHOLD=1.0 DISABLE_SPRING=1 bin/rails test
```

Note: The PRODUCTION server initializes with a fresh copy of the artsdata.ca database for performance reasons (code snippet related.) The DEV and TEST servers initialize the artsdata.ca database with a static local dump of the artsdata.ca triple store. To update the static dump of the triple store (beware tests may fail if data changes) uncomment the following line in config/initializers/artsdata_graph.rb: 

> `File.open("artsdata-dump.nt", "w") {|f| f << @@artsdata_graph.dump(:ntriples)}`


# Code Snippet
This server reponds to the Code Snippet Server stored in AWS Lamda Serverless Backend. The Footlight Code Snippet is included on client web pages to inject JSON-LD from Footlight augmented by artsdata.ca.

The code snippet is:

```
<script>
  (function(i,s,o,g,r,a,m){a=s.createElement(o),m=s.getElementsByTagName(o)[0];a.async=1;a.src= g+'?url='+i.location;m.parentNode.insertBefore(a,m)})(window,document,'script', 'https://graph.culturecreates.com/footlight/v2/event-markup');
</script>
```

The Amazon API Gateway is used to forward requests to the Code Snippet Server, cache requests for 1 hour, and format the reponse returned to the calling webpage like this:
```
<script>
 (function() {
    var data = {
        // JSON-LD Response from Code Snippet Server
        "@context": { "@vocab": "http://schema.org/"},
        ...
    };
    var script = document.createElement('script');
    script.type = "application/ld+json";
    script.innerHTML = JSON.stringify(data);
    document.getElementsByTagName('head')[0].appendChild(script);
})(document);
<script>
```

For the Javascript code of the Footlight Code Snippet Server see lib/assets/footlight-code-snippet-server.js.  The Code Snippet Server checks that the calling webpage url fits one of the listed patterns (i.e. "spec.qc.ca" : ["/spectacle/","/artiste/"]) before calling the Footlight Condenser to obtain the JSON-LD.

# Download production database
To develop with fresh data, download the production database to the dev environment.

> `heroku pg:backups:capture`

> `heroku pg:backups:download`

> `mv latest.dump.1 latest.dump`

> `./reload_db.sh`


# AWS S3 credentials

Load environment credentials for ACCESS_KEY_ID and SECRET_ACCESS_KEY to access S3. For DEV keep them in a local file called .aws_keys but NEVER check them into source control.
