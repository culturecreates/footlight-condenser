#!/usr/bin/env bash
# Restore operator-provided PostgreSQL custom dumps into NEW local QA DBs.
# No production connection, overwrite, migration, or automatic rollback.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
umask 077

usage() {
cat <<'HELP'
Usage: bash script/restore_acceptance_snapshots.sh --condenser FILE --wringer FILE --tag TOKEN [--pgport PORT] --status
       bash script/restore_acceptance_snapshots.sh --condenser FILE --wringer FILE --tag TOKEN [--pgport PORT] --confirm "RESTORE QA TOKEN"

Both FILEs must be locally available, authorized pg_dump -Fc archives.
--status is read-only. --confirm creates only two new local databases:
  footlight_condenser_acceptance_TOKEN
  footlight_wringer_acceptance_TOKEN
The Condenser working copy has schedules and monitoring disabled, and its
ar_internal_metadata environment set to development. Dumps are never changed.
If restore fails, the new databases are retained for manual inspection.
HELP
}

CON="" WR="" TAG="" MODE="" CONF="" PORT="${CONDENSER_PGPORT:-5433}"
while (($#)); do
  case "$1" in
    --condenser|--wringer|--tag|--pgport|--confirm)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Missing value for $1" >&2; exit 2; }
      case "$1" in
        --condenser) CON="$2";; --wringer) WR="$2";; --tag) TAG="$2";;
        --pgport) PORT="$2";; --confirm) CONF="$2";;
      esac
      shift 2;;
    --status) [[ -z "$MODE" ]] || { usage >&2; exit 2; }; MODE=status; shift;;
    -h|--help) usage; exit 0;;
    *) usage >&2; exit 2;;
  esac
done
[[ -n "$CON" && -n "$WR" && "$TAG" =~ ^[a-z0-9_]{1,18}$ ]] || { usage >&2; exit 2; }
[[ "$PORT" =~ ^[0-9]{1,5}$ && $((10#$PORT)) -ge 1 && $((10#$PORT)) -le 65535 ]] || {
  echo "Invalid PostgreSQL port" >&2; exit 2;
}
[[ -z "${PGHOST:-}" || "$PGHOST" == "/var/run/postgresql" ]] &&
[[ -z "${PGHOSTADDR:-}" && -z "${DATABASE_URL:-}" && -z "${TEST_DATABASE_URL:-}" &&
   -z "${PGSERVICE:-}" && -z "${PGOPTIONS:-}" && -z "${PGDATABASE:-}" ]] &&
[[ -z "${PGUSER:-}" || "$PGUSER" == "$(id -un)" ]] &&
[[ -z "${RAILS_ENV:-}" || "$RAILS_ENV" == development ]] || {
  echo "Unsafe PostgreSQL/Rails override; local socket only" >&2; exit 2;
}
[[ "$MODE" == status && -z "$CONF" || -z "$MODE" && "$CONF" == "RESTORE QA $TAG" ]] || {
  echo "Require --status or --confirm \"RESTORE QA $TAG\"" >&2; exit 2;
}
CON_DB="footlight_condenser_acceptance_$TAG"
WR_DB="footlight_wringer_acceptance_$TAG"
SOCKET=/var/run/postgresql
OWNER="$(id -un)"
for tool in psql pg_restore createdb flock; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
for dump in "$CON" "$WR"; do
  [[ -f "$dump" && -r "$dump" && ! -L "$dump" && -s "$dump" ]] || {
    echo "Archive absent, empty, unreadable or symlinked" >&2; exit 2;
  }
  pg_restore --list "$dump" >/dev/null || { echo "Not a valid pg_dump custom archive" >&2; exit 2; }
done
db_psql() {
  env -u PGHOSTADDR -u PGSERVICE -u PGOPTIONS -u PGDATABASE \
    psql -X -At -v ON_ERROR_STOP=1 -h "$SOCKET" -p "$PORT" -U "$OWNER" -d "$1" -c "$2"
}
db_exists() {
  [[ "$(db_psql postgres "SELECT count(*) FROM pg_database WHERE datname='$1';")" == 1 ]]
}
db_psql postgres 'SELECT 1;' >/dev/null
for db in "$CON_DB" "$WR_DB"; do
  if db_exists "$db"; then echo "REFUSED: target already exists: $db" >&2; exit 1; fi
done
printf 'Local QA targets (new only): %s and %s on %s:%s\n' "$CON_DB" "$WR_DB" "$SOCKET" "$PORT"
if [[ "$MODE" == status ]]; then
  echo 'READY TO RESTORE; no changes made'; exit 0
fi
lock_dir="${TMPDIR:-/tmp}/condenser-local-tests-$(id -u)"
mkdir -p -m 700 "$lock_dir"
exec {fd}>"$lock_dir/$PORT-acceptance-$TAG.lock"
flock -n "$fd" || { echo "Another acceptance restore is running" >&2; exit 1; }
for db in "$CON_DB" "$WR_DB"; do
  if db_exists "$db"; then echo "REFUSED: target appeared during preflight" >&2; exit 1; fi
done
restore_one() {
  local db="$1" dump="$2"
  env -u PGHOSTADDR createdb -h "$SOCKET" -p "$PORT" -U "$OWNER" "$db"
  if ! env -u PGHOSTADDR pg_restore --no-owner --no-privileges --single-transaction \
      --exit-on-error -h "$SOCKET" -p "$PORT" -U "$OWNER" -d "$db" "$dump"; then
    echo "RESTORE FAILED: $db is newly created; no automatic DROP or retry" >&2
    exit 1
  fi
}
restore_one "$CON_DB" "$CON"
restore_one "$WR_DB" "$WR"

# A working copy, not an unmodified production DB. No scheduler/monitoring.
# Never change either input dump. Do not boot Rails until this check passes.
db_psql "$CON_DB" "BEGIN;
  UPDATE websites SET schedule_every_days=NULL, schedule_time=NULL,
    last_refresh=NULL, monitorable=FALSE;
  UPDATE ar_internal_metadata SET value='development' WHERE key='environment';
  COMMIT;" >/dev/null
[[ "$(db_psql "$CON_DB" "SELECT value FROM ar_internal_metadata WHERE key='environment';")" == development ]] || {
  echo "REFUSED: Condenser environment not quarantined" >&2; exit 1;
}
[[ "$(db_psql "$CON_DB" "SELECT count(*) FROM websites WHERE schedule_every_days IS NOT NULL OR schedule_time IS NOT NULL;")" == 0 ]] || {
  echo "REFUSED: Condenser still has scheduled websites" >&2; exit 1;
}
echo "RESTORED and quarantined. Do NOT start Sidekiq, cron, or publishing workers."
echo "QA DBs: $CON_DB and $WR_DB (port $PORT). Input archives unchanged."
