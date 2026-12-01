#!/usr/bin/env bash
# Explicit, new-DB-only import of an authorized Wringer pg_dump -Fc snapshot.
# Never connects to production or touches Condenser's existing databases.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
umask 077

usage() {
  cat <<'HELP'
Usage: bash script/restore_wringer_acceptance.sh --dump FILE --tag TOKEN [--pgport PORT] --status
       bash script/restore_wringer_acceptance.sh --dump FILE --tag TOKEN [--pgport PORT] --confirm "RESTORE WRINGER TOKEN"

Restore ONLY the operator-provided Wringer custom-format PostgreSQL archive into
a NEW local DB called footlight_wringer_acceptance_TOKEN. --status does not
change any DB. A restore requires an exact confirmation and refuses existing
DBs. No DROP, migration, scheduled jobs, Condenser copy or outbound HTTP.
The restored database is marked default_transaction_read_only=on. Archive
contents remain unchanged. A failed restore leaves its new DB for inspection.
HELP
}

DUMP="" TAG="" CONF="" MODE="" PORT="${CONDENSER_PGPORT:-5433}"
while (($#)); do
  case "$1" in
    --dump|--tag|--pgport|--confirm)
      [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }
      case "$1" in
        --dump) DUMP="$2";; --tag) TAG="$2";; --pgport) PORT="$2";;
        --confirm) CONF="$2";;
      esac
      shift 2;;
    --status) [[ -z "$MODE" ]] || { usage >&2; exit 2; }; MODE=status; shift;;
    -h|--help) usage; exit 0;;
    *) usage >&2; exit 2;;
  esac
done
[[ -n "$DUMP" && "$TAG" =~ ^[a-z0-9_]{1,18}$ ]] || { usage >&2; exit 2; }
[[ "$PORT" =~ ^[0-9]{1,5}$ && $((10#$PORT)) -gt 0 && $((10#$PORT)) -le 65535 ]] || {
  echo "Invalid PostgreSQL port" >&2; exit 2;
}
[[ -z "${PGHOST:-}" || "$PGHOST" == /var/run/postgresql ]] &&
  [[ -z "${PGHOSTADDR:-}" && -z "${DATABASE_URL:-}" && -z "${TEST_DATABASE_URL:-}" &&
     -z "${PGSERVICE:-}" && -z "${PGDATABASE:-}" && -z "${PGOPTIONS:-}" ]] &&
  [[ -z "${PGUSER:-}" || "$PGUSER" == "$(id -un)" ]] &&
  [[ -z "${RAILS_ENV:-}" || "$RAILS_ENV" == development ]] || {
  echo "Refusing remote or overridden PostgreSQL/Rails environment" >&2; exit 2;
}
[[ "$MODE" == status && -z "$CONF" || -z "$MODE" && "$CONF" == "RESTORE WRINGER $TAG" ]] || {
  echo "Require --status or --confirm \"RESTORE WRINGER $TAG\"" >&2; exit 2;
}
[[ -f "$DUMP" && -r "$DUMP" && ! -L "$DUMP" && -s "$DUMP" ]] || {
  echo "Missing, unreadable, empty or symlinked archive" >&2; exit 2;
}
for tool in pg_restore psql createdb flock; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
pg_restore --list "$DUMP" >/dev/null || { echo "Invalid PostgreSQL custom archive" >&2; exit 2; }

DB="footlight_wringer_acceptance_$TAG"
SOCKET=/var/run/postgresql
OWNER="$(id -un)"
psql_admin() {
  env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
    psql -X -At -v ON_ERROR_STOP=1 -h "$SOCKET" -p "$PORT" -U "$OWNER" -d postgres -c "$1"
}
db_exists() {
  [[ "$(psql_admin "SELECT count(*) FROM pg_database WHERE datname='$DB';")" == 1 ]]
}
psql_admin "SELECT 1;" >/dev/null
if db_exists; then echo "REFUSED: local database already exists: $DB" >&2; exit 1; fi
printf 'Wringer local restore target: %s (socket=%s port=%s)\n' "$DB" "$SOCKET" "$PORT"
if [[ "$MODE" == status ]]; then echo "READY (read-only preflight)"; exit 0; fi

lockdir="${TMPDIR:-/tmp}/condenser-local-tests-$(id -u)"
mkdir -p -m 700 "$lockdir"
exec {lock_fd}>"$lockdir/$PORT-$DB.lock"
flock -n "$lock_fd" || { echo "Another restore holds the local DB lock" >&2; exit 1; }
if db_exists; then echo "REFUSED: target appeared during preflight" >&2; exit 1; fi

env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
  createdb -h "$SOCKET" -p "$PORT" -U "$OWNER" -T template0 "$DB"
if ! env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
    pg_restore --no-owner --no-privileges --single-transaction --exit-on-error \
      -h "$SOCKET" -p "$PORT" -U "$OWNER" -d "$DB" "$DUMP"; then
  echo "RESTORE FAILED: newly created $DB retained for inspection; no automatic DROP" >&2
  exit 1
fi
# This is a historical, read-only source; never serve it as a writable cache.
psql_admin "ALTER DATABASE \"$DB\" SET default_transaction_read_only = on;"
status="$(env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
  psql -X -At -v ON_ERROR_STOP=1 -h "$SOCKET" -p "$PORT" -U "$OWNER" -d "$DB" \
  -c 'SHOW default_transaction_read_only;')"
[[ "$status" == on ]] || { echo "Failed to apply read-only database default" >&2; exit 1; }
echo "RESTORED read-only Wringer cache: $DB (port $PORT). No Condenser DB changed."
