# Branch-isolated local tests

`script/run_local_tests.sh` supports local Linux/WSL PostgreSQL installations
with the `/var/run/postgresql` socket (default port 5433). It never connects to
staging or production. Requirements: the project's Ruby/Bundler dependencies,
`psql`, `flock`, Git and checksum utilities. Explicit initialization also needs
`sudo -u postgres` access. Build assets with `yarn build` before view tests.

## Usage

```bash
bash script/run_local_tests.sh --status
# Explicitly destroy/recreate ONLY the printed disposable branch test DB:
bash script/run_local_tests.sh --reset -- test/services/distillator/fresh_wringer_snapshot_test.rb
bash script/run_local_tests.sh -- test/services/distillator/fresh_wringer_snapshot_test.rb:12
bash script/run_local_tests.sh -- test/services/distillator --seed 1234
bash script/run_local_tests.sh
# Focused files first; run the rest only if the focused stage succeeds:
bash script/run_local_tests.sh --then-rest -- test/services/distillator/fresh_wringer_snapshot_test.rb
```

`--then-rest` accepts exact, unique whole test-file paths in the default Rails
suite (no directories, line filters, name filters, or runner options). It uses
Rails' own default file discovery, including its usual exclusions, and rejects
custom `DEFAULT_TEST` / `DEFAULT_TEST_EXCLUDE` settings. Both stages hold the
same database lock and use the unchanged guarded Rails entrypoint in separate
processes. A nonzero focused exit stops immediately; a nonzero remaining exit
fails the command. An empty remainder never triggers an unfiltered run.

The two Rails summaries together account for the normal suite's file scope;
they are not a single randomized run (cross-file order interactions may differ).
Skipped tests retain normal Rails semantics. Each invocation writes a fresh
combined SimpleCov report under `coverage/then-rest.XXXXXX/index.html`, merging
separate focused/remaining result sets without overwriting the usual report.
A failed or interrupted run may leave partial coverage. Run an ordinary full
suite for release/merge qualification when single-process interaction matters.

`--status` is read-only: exit 0 means ready; exit 1 means not ready. The normal
run refuses a missing extension, mismatched branch/schema checksum, mismatched
Rails schema fingerprint, wrong environment or pending migrations. It does not
repair any of these conditions. Tests may update fixtures/data as usual; this
tool prevents **automatic database reconstruction**, not ordinary test writes.

Database names include a branch slug and hash, staying within PostgreSQL's
63-byte limit. Switching to another branch chooses a different database. A
changed schema on the same branch requires a deliberate verified forward upgrade
or explicit reset of that disposable database. Two worktrees on the same branch share the default name: a database
lock prevents concurrent runs/resets through this tool. It cannot coordinate
with older launchers, direct Rails commands or manual SQL.

For another local PostgreSQL cluster or a separate explicitly disposable DB:

```bash
bash script/run_local_tests.sh --pgport 5432 --status
bash script/run_local_tests.sh --db footlight_condenser_my_fix_test --status
```

If an executor forbids Unix sockets, an already initialized disposable database
can use explicit numeric loopback TCP:

```bash
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55435 --db footlight_condenser_consolidation_d2_test --status
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55435 --db footlight_condenser_consolidation_d2_test -- test/helpers/place_selection_policy_test.rb
```

This option does not initialize or repair the database. TCP `--reset` is refused;
the reset path stays on the fixed local Unix socket. Only `127.0.0.1` is accepted,
not a hostname or arbitrary address. The same owner, database, port, extension,
schema fingerprints, pending-migration and lock checks apply. `PGHOSTADDR`, URL
overrides and inconsistent inherited `PGHOST` remain rejected before connecting.

Do not point a different branch at `footlight_condenser_keyed_qa_test` merely
because a previous command used that name. Do not use a restored snapshot as
a disposable test database. The wrapper rejects remote hosts, unexpected users,
non-test environments and connection URL overrides. Both supported test-DB
environment-variable spellings are pinned to the same selected database.

## Why reinstalling the extension did not fix the recurring failure

Rails uses `ar_internal_metadata.schema_sha1` to decide whether it must rebuild
the test database. A database reused by a branch with another schema can be
purged by `db:test:load_schema`, removing the extension installed moments before.
An unprivileged application role then cannot reinstall `pg_stat_statements`.
A separate custom checksum alone cannot prevent this Rails decision.

The wrapper checks both fingerprints. Its Ruby entrypoint uses Rails' native
test discovery, filters and reporters, but omits TestCommand's `test:prepare`
task. Before loading tests, it checks the actual Rails connection, extension,
Rails fingerprint and pending migrations, with automatic test-schema maintenance
disabled **only in this process**. Normal Rails commands, fixtures, database
constraints, application behavior and export contracts are unchanged.

`--reset` alone authorizes dropping/recreating the chosen database. The admin
connection installs the extension; schema loading and tests run as the local
user. There are no forced client disconnections, superuser grants or disabled
constraints. Existing fixture privilege/uniqueness problems are separate test
failures; this tool does not suppress them. Mocha teardown errors following a
fixture setup failure should be diagnosed from the first setup error.

## Wrapper regression tests

```bash
bundle exec ruby test/scripts/run_local_tests_test.rb
```

These tests use fake subprocesses and disposable files, without connecting to
PostgreSQL. They cover read-only status, stale fingerprints, branch isolation,
argument forwarding, explicit reset, unsafe inputs, locking and failure exits.
Real PostgreSQL verification should additionally exercise explicit initialization,
repeat runs, refusal after schema/fingerprint drift, pending migrations, and
last-good database contents surviving each refused run.

## Development build identifier

The browser header and title show Development, the worktree basename and the
short boot revision. A trailing asterisk means tracked changes at boot. Hover
or focus the header label for the full branch/revision, boot time, worktree
and effective PostgreSQL database/host/port from the live libpq connection (never credentials). The checkout identity
is captured once at development boot, not by running Git on each request.
Development hot reloads can change code after boot; restart to confirm a new
checkout. Staging, production and test do not expose these local details.

## Forward migration without a reset

```bash
bash script/run_local_tests.sh --migrate
bash script/run_local_tests.sh --migrate --then-rest -- test/services/health/operational_order_test.rb
```

An explicit `--migrate` uses the same local-only database guards and lock. It
requires an already initialized, owned test database, test metadata, and both
previous fingerprints identifying a committed schema in the current branch's
history. The actual Rails connection and previous structure must match.
Only forward pending migrations are applied; no database creation, dropping,
schema loading, test preparation, or automatic downgrade. The application
migrations themselves can change schema/data as designed. After migration
the actual schema is compared to the committed target, and only then are
both fingerprints updated. The comparison ignores ordering of independent
schema declarations and the known Heroku/local pg_stat_statements namespace,
not column options, index definitions, foreign keys or constraints. Unknown
schema syntax or differences fail closed. No migration is attempted for
uncommitted changes to db/schema.rb. A failed or partially applied migration
may need manual diagnosis or an explicit disposable DB reset; no false
certification or automatic repair occurs. The lock coordinates this runner,
not other clients. `--migrate` by itself prepares only; supply paths to run tests,
or combine with `--then-rest`. Cannot combine with `--status` or `--reset`.

## Keep local schema dumps out of Git

Development and test no longer dump db/schema.rb automatically after routine
migrations. Existing local edits are not discarded. When actually authoring
a migration, deliberately regenerate with `cui db:schema:dump` (using your
selected development database), or opt in to the automatic development dump
with `CONDENSER_DUMP_SCHEMA=1 cui db:migrate`. Review the resulting diff before
committing; hosted extension placement may differ. Production behavior is
unchanged. The guarded test runner always verifies against committed schema.
