#!/usr/bin/env bash
# Immutable-input preparation and saved-evidence Health acceptance only.
# No live discovery, refresh, import, publication or database reset.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
dump= cache= console= output= db= port=
while (($#)); do
  [[ $# -ge 2 ]] || { echo 'Each argument requires a value.' >&2; exit 2; }
  case "$1" in
    --dump) dump="$2";; --cache) cache="$2";; --console) console="$2";;
    --output-dir) output="$2";; --db) db="$2";; --pgport) port="$2";;
    *) echo "Unknown argument: $1" >&2; exit 2;;
  esac
  shift 2
done
[[ -f "$dump" && -f "$cache" && -f "$console" && -n "$output" && -n "$db" && -n "$port" ]] || {
  echo 'Required: --dump FILE --cache FILE --console FILE --output-dir NEW_DIR --db DISPOSABLE_TEST_DB --pgport LOCAL_PORT' >&2; exit 2;
}
[[ ! -e "$output" ]] || { echo 'Output directory must be new; existing evidence is never overwritten.' >&2; exit 2; }
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport "$port" --db "$db" --status
mkdir -m 700 "$output"
python3 -m unittest discover -s test/scripts -p pda_health_preparation_test.py
python3 script/qa/audit_pda_cleanup_candidates.py --dump "$dump" --cache "$cache" --console "$console" --output "$output/candidates.csv" > "$output/audit.log"
python3 script/qa/prepare_pda_health_data.py --dump "$dump" --cache "$cache" --classification-csv "$output/candidates.csv" --output "$output/reduced.json" > "$output/preparation.log"
PDA_HEALTH_FIXTURE="$output/reduced.json" bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport "$port" --db "$db" -- test/contracts/pda_reduced_health_contract.rb
