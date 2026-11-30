#!/usr/bin/env bash
# Read-only (except fetch-cache effects) Danse Danse acceptance against an
# explicitly chosen LOCAL nonproduction QA database. Never run Rails directly.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

usage() {
  cat <<'HELP'
Usage: bash script/run_danse_danse_qa.sh --db LOCAL_QA_DB --pgport PORT

Requires a locally accessible, non-test, nonproduction PostgreSQL database
with the unscheduled shadow dansedansetest-ca website linked to dansedanse-ca.
Nothing is created or initialized; never use --reset or a test database.
HELP
}

DB=""
PORT=""
while (($#)); do
  case "$1" in
    --db|--pgport)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Missing value for $1" >&2; exit 2; }
      if [[ "$1" == --db ]]; then DB="$2"; else PORT="$2"; fi
      shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2;;
  esac
done

[[ -n "$DB" && -n "$PORT" ]] || { usage >&2; exit 2; }
[[ "$DB" =~ ^[a-zA-Z0-9_-]+$ && ${#DB} -le 63 ]] || {
  echo "Refusing invalid QA database name" >&2; exit 2;
}
lower_db="${DB,,}"
[[ "$lower_db" != *production* && "$lower_db" != *prod* && "$lower_db" != *_test && "$lower_db" != *test_* ]] || {
  echo "Refusing production or test database name" >&2; exit 2;
}
[[ "$PORT" =~ ^[0-9]+$ && ${#PORT} -le 5 && $((10#$PORT)) -ge 1 && $((10#$PORT)) -le 65535 ]] || {
  echo "Invalid PostgreSQL port" >&2; exit 2;
}
[[ -z "${PGHOST:-}" || "$PGHOST" == "/var/run/postgresql" ]] || {
  echo "Refusing nonlocal PGHOST" >&2; exit 2;
}
[[ -z "${PGHOSTADDR:-}" && -z "${DATABASE_URL:-}" && -z "${TEST_DATABASE_URL:-}" ]] || {
  echo "Refusing connection URL or PGHOSTADDR override" >&2; exit 2;
}
[[ -z "${RAILS_ENV:-}" || "$RAILS_ENV" == development ]] || {
  echo "Refusing nondevelopment Rails environment" >&2; exit 2;
}
[[ -z "${PGUSER:-}" || "$PGUSER" == "$(id -un)" ]] || {
  echo "Refusing unexpected PGUSER" >&2; exit 2;
}

echo "Danse Danse read-only acceptance: local database=$DB port=$PORT environment=development" >&2
env -u PGHOSTADDR -u PGDATABASE -u PGOPTIONS -u PGSERVICE -u PGSERVICEFILE \
  -u DATABASE_URL -u TEST_DATABASE_URL \
  RAILS_ENV=development DISABLE_SPRING=1 PGHOST=/var/run/postgresql \
  PGPORT="$PORT" PGUSER="$(id -un)" \
  "FOOTLIGHT-CONDENSER-DB_DEV=$DB" CONDENSER_DANSE_DANSE_QA_DB="$DB" \
  bundle exec rails runner script/check_danse_danse_qa.rb
