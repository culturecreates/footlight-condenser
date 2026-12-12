#!/usr/bin/env bash
# Read-only acceptance only. Database restore, migration and explicit QA repairs
# are separate operations; this entry point never creates/resets a database.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ "${RAILS_ENV:-development}" == development ]] || { echo 'Development QA environment required.' >&2; exit 2; }
[[ "${FOOTLIGHT_CONDENSER_DB_DEV:-}" == footlight_condenser_review_work ]] || { echo 'Explicit isolated review work database required.' >&2; exit 2; }
[[ "${PGHOST:-}" == 127.0.0.1 && -z "${PGHOSTADDR:-}" && -z "${DATABASE_URL:-}" ]] || { echo 'Explicit loopback PostgreSQL only; unset connection URL overrides.' >&2; exit 2; }
[[ "${PGPORT:-}" =~ ^[0-9]+$ ]] || { echo 'Explicit local PostgreSQL port required.' >&2; exit 2; }
git diff --quiet HEAD && [[ -z "$(git ls-files --others --exclude-standard)" ]] || { echo 'Commit the harness/implementation before qualification.' >&2; exit 2; }
export REVIEW_SOURCE="$(git rev-parse HEAD)"
export REVIEW_TREE="$(git rev-parse 'HEAD^{tree}')"
export REVIEW_OUTPUT_DIR="${REVIEW_OUTPUT_DIR:-/tmp/content-review-results}"
[[ "$REVIEW_OUTPUT_DIR" == /tmp/* ]] || { echo 'Use a private /tmp output directory.' >&2; exit 2; }
mkdir -p "$REVIEW_OUTPUT_DIR"
export RAILS_ENV=development REPLAY_FETCH=1
export PGOPTIONS='-c default_transaction_read_only=on'
export RUBYOPT="-r$(pwd)/script/content_review/offline_guard.rb"
python3 - <<'PY'
import os,json,pathlib,hashlib,subprocess
result={'source':os.environ['REVIEW_SOURCE'],'tree':os.environ['REVIEW_TREE'],'commands':[],'runtime':{}}
for program,args in [('ruby',['--version']),('node',['--version']),('postgres',['--version'])]:
 result['runtime'][program]=subprocess.check_output([program,*args],text=True).strip()
result['scope']='Read-only saved-input QA; original/work local databases; no restoration, correction or publication.'
pathlib.Path(os.environ['REVIEW_OUTPUT_DIR'],'run.json').write_text(json.dumps(result,indent=2)+'\n')
PY
run_stage() {
  local name="$1"; shift
  if "$@" > "$REVIEW_OUTPUT_DIR/$name.json" 2> "$REVIEW_OUTPUT_DIR/$name.stderr"; then
    printf '%s EXECUTED — inspect the saved report status\n' "$name"
  else
    printf '%s FAIL — see saved result/stderr\n' "$name" >&2
    return 1
  fi
}
run_stage preservation-before ruby script/content_review/verify_preservation.rb
run_stage inventory bin/rails runner script/content_review/inspect_saved.rb
run_stage danse-casebook bin/rails runner script/content_review/capture_casebook.rb
run_stage cogeco-diagnostics bin/rails runner script/content_review/cogeco_diagnostics.rb
run_stage real-acceptance bin/rails runner script/content_review/real_acceptance.rb
run_stage preservation-after ruby script/content_review/verify_preservation.rb
