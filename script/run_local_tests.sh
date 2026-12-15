#!/usr/bin/env bash
# Safe local Rails test runner for Condenser worktrees (PostgreSQL 17).
# No implicit schema changes. Initialization requires --reset; forward upgrades require --migrate.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

usage() {
  cat <<'HELP'
Usage: bash script/run_local_tests.sh [--db NAME] [--pgport PORT] [--pghost 127.0.0.1] [--status|--reset|--then-rest] [--migrate] [--] [test paths...]

Defaults to an isolated *_test database derived from the current Git branch.
--status  Check the database without making changes or running tests (exit 1 if not ready).
--migrate Explicitly upgrade an existing guarded test database using forward migrations.
          Verify actual schema before and after; never drop/reload the DB or write db/schema.rb.
          CONDENSER_PREVIOUS_SCHEMA_STASH=<full stash SHA> explicitly permits recovery
          of a fingerprint-matching local dump proven equivalent to its committed ancestor.
          Can combine with --then-rest. Without test paths or --then-rest, migrate only.
--then-rest  Run specified whole test files first; on success run the remaining default Rails suite.
             Accepts exact test file paths only; cannot be combined with --status or --reset.
--reset   DESTRUCTIVE: recreate ONLY the named local *_test database, install
          pg_stat_statements as postgres, load schema, then run the tests.
Without --reset or --migrate, refuse any schema mismatch instead of letting Rails purge it.
--pghost 127.0.0.1 opts into loopback TCP for non-reset runs only. Unix socket
transport remains the default; remote addresses and TCP resets are refused.
HELP
}

branch="$(git branch --show-current)"
[[ -n "$branch" ]] || { echo 'Refusing detached HEAD: choose an explicit branch.' >&2; exit 2; }
slug="$(printf %s "$branch" | tr -cs '[:alnum:]' '_' | cut -c1-25)"
branch_hash="$(printf %s "$branch" | sha256sum | cut -c1-8)"
DB="footlight_condenser_${slug}_${branch_hash}_test"
PORT="${CONDENSER_PGPORT:-5433}"
LOCAL_HOST='/var/run/postgresql'
MODE=run
MIGRATE=0
while (($#)); do
  case "$1" in
    --db|--pgport|--pghost)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Missing value for $1" >&2; exit 2; }
      case "$1" in --db) DB="$2";; --pgport) PORT="$2";; --pghost) LOCAL_HOST="$2";; esac
      shift 2;;
    --migrate)
      [[ "$MIGRATE" == 0 ]] || { echo 'Duplicate --migrate.' >&2; exit 2; }
      MIGRATE=1; shift;;
    --reset|--status|--then-rest)
      [[ "$MODE" == run ]] || { echo 'Choose only one of --reset, --status and --then-rest.' >&2; exit 2; }
      MODE="${1#--}"; shift;;
    --) shift; break;;
    -h|--help) usage; exit 0;;
    -*) echo "Unknown option: $1" >&2; usage >&2; exit 2;;
    *) break;;
  esac
done

if [[ "$MIGRATE" == 1 && ( "$MODE" == status || "$MODE" == reset ) ]]; then
  echo 'Cannot combine --migrate with --status or --reset.' >&2; exit 2
fi

if [[ "$MODE" == then-rest ]]; then
  (($# > 0)) || { echo '--then-rest requires one or more whole test file paths.' >&2; exit 2; }
  for path in "$@"; do
    [[ "$path" =~ ^test/[A-Za-z0-9_./-]+_test\.rb$ && -f "$path" ]] || {
      echo "--then-rest requires exact existing test file paths (no line/name filters or directories): $path" >&2; exit 2;
    }
  done
fi

# Local and explicitly disposable only; no forced backend disconnections.
[[ "$DB" =~ ^footlight_condenser_[A-Za-z0-9_]+_test$ && ${#DB} -le 63 ]] || {
  echo "Refusing unsafe test database name: $DB" >&2; exit 2;
}
[[ "$PORT" =~ ^[0-9]+$ && ${#PORT} -le 5 && $((10#$PORT)) -ge 1 && $((10#$PORT)) -le 65535 ]] || {
  echo "Invalid PostgreSQL port: $PORT" >&2; exit 2;
}
[[ "$LOCAL_HOST" == /var/run/postgresql || "$LOCAL_HOST" == 127.0.0.1 ]] || {
  echo "Refusing nonlocal --pghost." >&2; exit 2;
}
[[ "$MODE" != reset || "$LOCAL_HOST" == /var/run/postgresql ]] || {
  echo "TCP reset is not supported; initialize a new disposable database explicitly." >&2; exit 2;
}
[[ -z "${PGHOST:-}" || "$PGHOST" == "$LOCAL_HOST" ]] || {
  echo 'Refusing nonlocal PGHOST.' >&2; exit 2;
}
# libpq prioritizes hostaddr over host (including a Unix-socket PGHOST).
# Reject inherited remote addressing before ANY psql/sudo/Rails operations,
# including destructive --reset, and scrub even an empty inherited variable.
[[ -z "${PGHOSTADDR:-}" ]] || {
  echo 'Refusing PGHOSTADDR: this runner requires the selected local transport.' >&2; exit 2;
}
[[ -z "${PGUSER:-}" || "$PGUSER" == "$(id -un)" ]] || {
  echo 'Refusing unexpected PGUSER.' >&2; exit 2;
}
[[ -z "${DATABASE_URL:-}" && -z "${TEST_DATABASE_URL:-}" ]] || {
  echo 'Unset DATABASE_URL and TEST_DATABASE_URL first.' >&2; exit 2;
}
[[ -z "${RAILS_ENV:-}" || "$RAILS_ENV" == test ]] || {
  echo 'Refusing non-test RAILS_ENV.' >&2; exit 2;
}
[[ -f db/schema.rb && -f config/database.yml ]] || { echo 'Not a Condenser Rails root.' >&2; exit 2; }
OWNER="$(id -un)"
SCHEMA_SHA="$(sha256sum db/schema.rb | awk '{print $1}')"
RAILS_SCHEMA_SHA="$(sha1sum db/schema.rb | awk '{print $1}')"
SCHEMA_VERSION="$(sed -nE 's/^ActiveRecord::Schema\[[^]]+\]\.define\(version: ([0-9_]+)\).*/\1/p' db/schema.rb | tr -d '_')"
[[ "$SCHEMA_VERSION" =~ ^[0-9]{14}$ ]] || { echo 'Cannot read schema version.' >&2; exit 2; }

psql_test() {
  env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE psql -X -v ON_ERROR_STOP=1 \
    -h "$LOCAL_HOST" -p "$PORT" -U "$OWNER" -d "$DB" "$@"
}
psql_admin() {
  env -u PGHOSTADDR sudo -u postgres psql -X -v ON_ERROR_STOP=1 \
    -h "$LOCAL_HOST" -p "$PORT" -U postgres -d postgres "$@"
}
rails_test_env() {
  env -u PGHOSTADDR -u DATABASE_URL -u TEST_DATABASE_URL -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
    RAILS_ENV=test DISABLE_SPRING=1 PGHOST="$LOCAL_HOST" PGPORT="$PORT" PGUSER="$OWNER" \
    SCHEMA="$PWD/db/schema.rb" CONDENSER_LOCAL_TEST_DB="$DB" \
    "FOOTLIGHT-CONDENSER-DB_TEST=$DB" "FOOTLIGHT_CONDENSER_DB_TEST=$DB" "$@"
}
ready() {
  local state version current_sha
  state="$(psql_test -At -c "SELECT CASE WHEN
      to_regclass('public.websites') IS NOT NULL AND
      to_regclass('public.schema_migrations') IS NOT NULL AND
      to_regclass('public.ar_internal_metadata') IS NOT NULL AND
      EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements')
    THEN 'ready' ELSE 'missing' END;" 2>/dev/null)" || return 1
  [[ "$state" == ready ]] || { echo 'Missing schema tables or pg_stat_statements.' >&2; return 1; }
  version="$(psql_test -At -c 'SELECT MAX(version) FROM schema_migrations;' 2>/dev/null)" || return 1
  [[ "$version" == "$SCHEMA_VERSION" ]] || { echo 'Migration version does not match this branch.' >&2; return 1; }
  [[ "$(psql_test -At -c "SELECT value FROM ar_internal_metadata WHERE key='environment';" 2>/dev/null)" == test ]] || return 1
  current_sha="$(psql_test -At -c "SELECT value FROM ar_internal_metadata WHERE key='condenser_test_schema_sha';" 2>/dev/null)" || return 1
  [[ "$current_sha" == "$SCHEMA_SHA" ]] || { echo 'Branch schema checksum does not match.' >&2; return 1; }
  current_sha="$(psql_test -At -c "SELECT value FROM ar_internal_metadata WHERE key='schema_sha1';" 2>/dev/null)" || return 1
  [[ "$current_sha" == "$RAILS_SCHEMA_SHA" ]] || { echo 'Rails schema checksum does not match; automatic preparation refused.' >&2; return 1; }
}

printf 'Condenser tests: branch=%s db=%s PostgreSQL=%s:%s schema=%s\n' \
  "$branch" "$DB" "$LOCAL_HOST" "$PORT" "$SCHEMA_VERSION" >&2

if [[ "$MODE" == status ]]; then
  if ready; then echo 'READY'; exit 0; else echo 'NOT READY (no changes made)'; exit 1; fi
fi

# Serialize cooperating runners, including migrations and resets. Do not disconnect existing clients.
command -v flock >/dev/null || { echo 'flock is required to protect this test database.' >&2; exit 2; }
lock_dir="${TMPDIR:-/tmp}/condenser-local-tests-$(id -u)"
mkdir -p -m 700 "$lock_dir"
exec {lock_fd}>"$lock_dir/${PORT}-${DB}.lock"
flock -n "$lock_fd" || { echo 'Another local test run/reset/migration is using this database.' >&2; exit 1; }

if [[ "$MODE" == reset ]]; then
  command -v sudo >/dev/null || { echo 'sudo required for explicit test DB reset.' >&2; exit 2; }
  echo "DESTRUCTIVE --reset explicitly requested: deleting ONLY $DB on port $PORT" >&2
  psql_admin -c "DROP DATABASE IF EXISTS \"$DB\";"
  psql_admin -c "CREATE DATABASE \"$DB\" OWNER \"$OWNER\" TEMPLATE template0;"
  env -u PGHOSTADDR sudo -u postgres psql -X -v ON_ERROR_STOP=1 -h "$LOCAL_HOST" -p "$PORT" -U postgres -d "$DB" \
    -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements WITH SCHEMA public;'
  rails_test_env bin/rails db:schema:load
  psql_test -c \
    "INSERT INTO ar_internal_metadata (key, value, created_at, updated_at)
       VALUES ('condenser_test_schema_sha', '$SCHEMA_SHA', NOW(), NOW())
       ON CONFLICT (key) DO UPDATE SET value=EXCLUDED.value, updated_at=NOW();"
fi

if [[ "$MIGRATE" == 1 ]]; then
  # The Ruby entrypoint independently validates the actual connection and
  # previous/current schema structure before changing the migration metadata.
  rails_test_env bundle exec ruby script/support/migrate_local_test_database.rb
  if ! ready; then
    echo 'Migration verification failed; no tests started.' >&2; exit 1
  fi
  if [[ "$MODE" == run && $# == 0 ]]; then
    echo 'READY (verified migration; no tests requested)'
    exit 0
  fi
fi

if ! ready; then
  echo 'REFUSED: test DB does not match this branch schema/extension/environment.' >&2
  echo "Use --migrate for a verified forward upgrade, or --reset only if deletion of $DB is intended." >&2
  exit 1
fi

# Use Rails' native test runner, but never its automatic db:test:prepare path.
# The Ruby entrypoint checks actual Rails configuration and pending migrations,
# then disables only automatic test-schema maintenance for this process.
if [[ "$MODE" == then-rest ]]; then
  # Use the installed Rails version's default discovery, without loading tests.
  # Capture planner errors rather than treating an empty failed plan as success.
  remaining_plan="$(rails_test_env bundle exec ruby script/support/test_partition.rb "$@")"
  remaining=()
  if [[ -n "$remaining_plan" ]]; then
    mapfile -t remaining <<< "$remaining_plan"
  fi

  # Hold the existing DB lock across both stages. New processes prevent
  # accidental test-runner filters or state from carrying to the next stage.
  mkdir -p coverage
  report_dir="$(mktemp -d coverage/then-rest.XXXXXX)"
  printf 'Stage 1/2: %s focused files; combined coverage: %s/index.html\n' "$#" "$report_dir" >&2
  if CONDENSER_PARTITION_COVERAGE_DIR="$report_dir" CONDENSER_PARTITION_PHASE=focused \
      rails_test_env bundle exec ruby script/support/run_local_tests.rb "$@"; then
    :
  else
    result=$?
    echo 'Focused tests failed; remaining suite NOT run.' >&2
    exit "$result"
  fi
  if ((${#remaining[@]} > 0)); then
    printf 'Stage 2/2: %s remaining files (focused files excluded)\n' "${#remaining[@]}" >&2
    CONDENSER_PARTITION_COVERAGE_DIR="$report_dir" CONDENSER_PARTITION_PHASE=remaining \
      rails_test_env bundle exec ruby script/support/run_local_tests.rb "${remaining[@]}"
  else
    echo 'Stage 2/2: no remaining test files.' >&2
  fi
  printf 'Both stages passed; combined coverage: %s/index.html\n' "$report_dir" >&2
else
  rails_test_env bundle exec ruby script/support/run_local_tests.rb "$@"
fi
