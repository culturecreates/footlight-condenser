#!/usr/bin/env bash
# Auto-discover the unique eligible local Danse Danse shadow QA database.
# No automatic creation, migration, schema reload, import, or test-DB fallback.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

usage() {
  cat <<'HELP'
Usage: bash script/run_danse_danse_qa.sh [--status] [--db NAME] [--pgport PORT]

Automatically searches local project PostgreSQL databases for exactly one
unscheduled shadow dansedansetest-ca copy linked to dansedanse-ca.
By default, checks both local ports 5433 and 5432 (or only
CONDENSER_PGPORT when set); specify --pgport to use a particular LOCAL cluster. --status checks selection only (no Rails or network fetching).
--db is an optional disambiguation override, with identical identity checks.
Zero or multiple matches cause a safe refusal. This script never resets data.
HELP
}

DB=""
PORT="${CONDENSER_PGPORT:-}"
STATUS=false
while (($#)); do
  case "$1" in
    --status) $STATUS && { echo "Repeated --status" >&2; exit 2; }; STATUS=true; shift;;
    --db|--pgport)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Missing value for $1" >&2; exit 2; }
      if [[ "$1" == --db ]]; then DB="$2"; else PORT="$2"; fi
      shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2;;
  esac
done

SOCKET=/var/run/postgresql
OWNER="$(id -un)"
if [[ -n "$PORT" ]]; then
  [[ "$PORT" =~ ^[0-9]+$ && ${#PORT} -le 5 && $((10#$PORT)) -ge 1 && $((10#$PORT)) -le 65535 ]] || {
    echo "Invalid PostgreSQL port" >&2; exit 2;
  }
fi
[[ -z "${PGHOST:-}" || "$PGHOST" == "$SOCKET" ]] || { echo "Refusing nonlocal PGHOST" >&2; exit 2; }
[[ -z "${PGHOSTADDR:-}" && -z "${DATABASE_URL:-}" && -z "${TEST_DATABASE_URL:-}" ]] || {
  echo "Refusing connection URL or PGHOSTADDR override" >&2; exit 2;
}
[[ -z "${RAILS_ENV:-}" || "$RAILS_ENV" == development ]] || {
  echo "Refusing nondevelopment Rails environment" >&2; exit 2;
}
[[ -z "${PGUSER:-}" || "$PGUSER" == "$OWNER" ]] || { echo "Refusing unexpected PGUSER" >&2; exit 2; }
command -v psql >/dev/null || { echo "psql required" >&2; exit 2; }

psql_local() {
  env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
    psql -X -At -v ON_ERROR_STOP=1 -h "$SOCKET" -p "$PORT" -U "$OWNER" "$@"
}
safe_name() {
  [[ "$1" =~ ^[a-zA-Z0-9_-]+$ && ${#1} -le 63 ]] || return 1
  local lower="${1,,}"
  [[ "$lower" != *prod* && "$lower" != *_test && "$lower" != *test_* && "$lower" != test* ]]
}
eligible() {
  local database="$1" schema env_name count
  safe_name "$database" || return 1
  schema="$(psql_local -d "$database" -c "SELECT CASE WHEN
      to_regclass('public.websites') IS NOT NULL AND
      to_regclass('public.ar_internal_metadata') IS NOT NULL AND
      (SELECT COUNT(*) FROM information_schema.columns
        WHERE table_schema='public' AND table_name='websites'
          AND column_name IN ('id', 'seedurl', 'test_copy_of_website_id',
            'distillator_mode', 'schedule_every_days', 'schedule_time'))=6
      THEN 'ready' ELSE 'missing' END;" 2>/dev/null)" || return 1
  [[ "$schema" == ready ]] || return 1
  env_name="$(psql_local -d "$database" -c "SELECT value FROM ar_internal_metadata WHERE key='environment';" 2>/dev/null)" || return 1
  [[ "$env_name" == development ]] || return 1
  count="$(psql_local -d "$database" -c "SELECT COUNT(*) FROM websites qa
      JOIN websites original ON original.id = qa.test_copy_of_website_id
      WHERE qa.seedurl='dansedansetest-ca' AND original.seedurl='dansedanse-ca'
      AND qa.distillator_mode='shadow' AND qa.schedule_every_days IS NULL
      AND qa.schedule_time IS NULL;" 2>/dev/null)" || return 1
  [[ "$count" == 1 ]]
}

matches=()
ports=(5433 5432)
[[ -n "$PORT" ]] && ports=("$PORT")
for checked_port in "${ports[@]}"; do
  PORT="$checked_port"
if [[ -n "$DB" ]]; then
  safe_name "$DB" || { echo "Unsafe QA database name: $DB" >&2; exit 2; }
  if eligible "$DB"; then matches+=("$PORT:$DB"); fi
else
  names="$(psql_local -d postgres -c "SELECT datname FROM pg_database WHERE datallowconn
      AND NOT datistemplate AND (datname ILIKE '%footlight%' OR
      datname ILIKE '%condenser%' OR datname ILIKE '%danse%')
      ORDER BY datname;" 2>/dev/null)" || {
    echo "Unable to enumerate local PostgreSQL on port $PORT; skipping unavailable cluster" >&2
    continue
  }
  while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    safe_name "$candidate" || continue
    if eligible "$candidate"; then matches+=("$PORT:$candidate"); fi
  done <<< "$names"
fi
done

if ((${#matches[@]} != 1)); then
  printf 'Expected exactly one eligible local Danse Danse QA database; found %s across checked ports.\n' "${#matches[@]}" >&2
  if ((${#matches[@]} > 1)); then
    printf 'Matches:\n' >&2
    printf '  %s\n' "${matches[@]}" >&2
    echo "Specify --db to disambiguate (identity is still verified)." >&2
  else
    echo "No DB was changed; configure the copy or specify --db/--pgport." >&2
  fi
  exit 1
fi

PORT="${matches[0]%%:*}"
DB="${matches[0]#*:}"
printf 'Danse Danse QA: database=%s PostgreSQL=%s:%s environment=development\n' "$DB" "$SOCKET" "$PORT" >&2
if $STATUS; then echo READY; exit 0; fi

env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
  -u DATABASE_URL -u TEST_DATABASE_URL \
  RAILS_ENV=development DISABLE_SPRING=1 PGHOST="$SOCKET" \
  PGPORT="$PORT" PGUSER="$OWNER" \
  "FOOTLIGHT_CONDENSER_DB_DEV=$DB" "FOOTLIGHT-CONDENSER-DB_DEV=$DB" CONDENSER_DANSE_DANSE_QA_DB="$DB" \
  bundle exec rails runner script/check_danse_danse_qa.rb
