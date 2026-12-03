#!/usr/bin/env bash
# Explicitly authorized, backup-first upgrade of the isolated Danse Danse QA DB.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

usage() {
  cat <<'HELP'
Usage: bash script/upgrade_danse_danse_qa.sh --status
       bash script/upgrade_danse_danse_qa.sh --apply --confirm "MIGRATE dansedansetest-ca"

--status is read-only. --apply backs up the exact automatically located local
QA database and runs ONLY migrations 20261130090000 and 20261130100000.
Neither option resets the database or creates a website.
HELP
}

MODE=""
CONFIRM=""
while (($#)); do
  case "$1" in
    --status|--apply)
      [[ -z "$MODE" ]] || { usage >&2; exit 2; }
      MODE="${1#--}"; shift;;
    --confirm)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      CONFIRM="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) usage >&2; exit 2;;
  esac
done
[[ -n "$MODE" ]] || { usage >&2; exit 2; }
if [[ "$MODE" == apply ]]; then
  [[ "$CONFIRM" == 'MIGRATE dansedansetest-ca' ]] || {
    echo 'Refusing without --confirm "MIGRATE dansedansetest-ca"' >&2; exit 2;
  }
else
  [[ -z "$CONFIRM" ]] || { echo '--confirm requires --apply' >&2; exit 2; }
fi

# Use the established auto-discovery/identity rules, including its safety checks.
locator="$(bash script/run_danse_danse_qa.sh --locate)" || exit 1
read -r DB PORT <<< "$locator"
[[ -n "$DB" && "$PORT" =~ ^[0-9]+$ ]] || { echo 'Invalid QA locator output' >&2; exit 1; }
SOCKET=/var/run/postgresql
OWNER="$(id -un)"
run_psql() {
  env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
    psql -X -At -v ON_ERROR_STOP=1 -h "$SOCKET" -p "$PORT" -U "$OWNER" -d "$DB" "$@"
}

for version in 20261130090000 20261130100000; do
  compgen -G "db/migrate/${version}_*.rb" >/dev/null || {
    echo "Reviewed migration file missing: $version" >&2; exit 1;
  }
done

# Require a clean older schema, not a partially migrated or drifted state.
state="$(run_psql -c "SELECT
  (SELECT COUNT(*) FROM schema_migrations WHERE version IN ('20261130090000','20261130100000')),
  (SELECT COUNT(*) FROM information_schema.columns WHERE table_schema='public'
    AND table_name='websites' AND column_name IN
    ('resource_list_refresh_plan','auto_pair_events','exclude_past_events')),
  (SELECT COUNT(*) FROM (VALUES ('resource_list_exclusions'),
    ('resource_list_refresh_runs'),('resource_list_date_evidences')) AS t(name)
    WHERE to_regclass('public.' || t.name) IS NOT NULL);")" || {
  echo 'QA baseline verification failed; no changes made.' >&2; exit 1;
}
IFS='|' read -r migrations columns tables <<< "$state"
printf 'QA %s:%s reviewed_migrations=%s/2 columns=%s/3 tables=%s/3\n' \
  "$DB" "$PORT" "$migrations" "$columns" "$tables"
if [[ "$migrations" == 2 && "$columns" == 3 && "$tables" == 3 ]]; then
  echo 'ALREADY UPDATED; no changes needed.'
  exit 0
fi
if [[ "$migrations" != 0 || "$columns" != 0 || "$tables" != 0 ]]; then
  echo 'PARTIAL/DRIFTED SCHEMA: refusing automatic upgrade; manual review required.' >&2
  exit 1
fi
[[ "$MODE" == apply ]] || { echo 'PREPARED: two additive migrations pending; nothing changed.'; exit 0; }

for required in pg_dump pg_restore sha256sum flock; do
  command -v "$required" >/dev/null || { echo "Missing tool: $required" >&2; exit 2; }
done

umask 077
backup_dir="$PWD/tmp/danse-danse-qa-backups"
mkdir -p -m 700 "$backup_dir"
chmod 700 "$backup_dir"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
backup="$backup_dir/$DB-$PORT-$stamp.dump"

lock_dir="${TMPDIR:-/tmp}/condenser-local-tests-$(id -u)"
mkdir -p -m 700 "$lock_dir"
exec {lock_fd}>"$lock_dir/$PORT-$DB.lock"
flock -n "$lock_fd" || { echo 'QA database is locked by another cooperating script' >&2; exit 1; }

# Protect against a migration occurring after discovery/preflight.
[[ "$(run_psql -c "SELECT COUNT(*) FROM schema_migrations
    WHERE version IN ('20261130090000','20261130100000');")" == 0 ]] || {
  echo 'QA schema changed; refusing.' >&2; exit 1;
}
echo "Backing up $DB on local port $PORT" >&2
env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
  pg_dump -Fc -h "$SOCKET" -p "$PORT" -U "$OWNER" -d "$DB" -f "$backup"
[[ -s "$backup" ]] || { echo 'Backup is empty; refusing.' >&2; exit 1; }
pg_restore --list "$backup" >/dev/null || { echo 'Backup cannot be read; refusing.' >&2; exit 1; }
sha256sum "$backup" > "$backup.sha256"
echo "Backup verified: $backup" >&2

for version in 20261130090000 20261130100000; do
  env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
    -u DATABASE_URL -u TEST_DATABASE_URL \
    RAILS_ENV=development DISABLE_SPRING=1 PGHOST="$SOCKET" PGPORT="$PORT" PGUSER="$OWNER" \
    "FOOTLIGHT_CONDENSER_DB_DEV=$DB" "FOOTLIGHT-CONDENSER-DB_DEV=$DB" \
    CONDENSER_DANSE_DANSE_QA_DB="$DB" CONDENSER_DANSE_DANSE_QA_MIGRATE=authorized \
    bundle exec ruby script/support/migrate_danse_danse_qa.rb "$version" || {
      echo "Failed during migration $version. Backup: $backup. No automatic rollback." >&2
      exit 1
    }
done

bash script/run_danse_danse_qa.sh --status
echo "QA schema upgraded. Backup: $backup"
