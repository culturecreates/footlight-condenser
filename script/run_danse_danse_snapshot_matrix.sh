#!/usr/bin/env bash
# Replay original Danse Danse JSON only in the safe branch-isolated test DB.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if (($# != 0)); then
  echo "Usage: bash script/run_danse_danse_snapshot_matrix.sh (no arguments)" >&2
  exit 2
fi

directory="$PWD/tmp/danse-danse-parity"
[[ -d "$directory" ]] || {
  echo "No baseline. First run: bash script/run_danse_danse_qa.sh --snapshot" >&2
  exit 1
}
mapfile -t files < <(find "$directory" -maxdepth 1 -type f -name 'original-*.json' -print | sort -r)
((${#files[@]} > 0)) || {
  echo "No original Danse Danse JSON under tmp/danse-danse-parity." >&2
  exit 1
}
snapshot="${files[0]}"
[[ -r "$snapshot" && ! -L "$snapshot" ]] || { echo "Snapshot unreadable or unsafe." >&2; exit 1; }

printf 'Danse Danse baseline replay: local snapshot=%s\n' "$snapshot" >&2
printf 'Using branch-isolated test runner; never touching QA database.\n' >&2
DANSE_DANSE_BASELINE_JSON="$snapshot" bash script/run_local_tests.sh -- \
  test/services/resource_lists/danse_danse_baseline_replay_test.rb \
  test/services/resource_lists/snapshot_language_parity_test.rb \
  test/services/resource_lists/bilingual_property_audit_test.rb \
  test/services/resource_lists/independent_language_fingerprint_parity_test.rb \
  test/services/resource_lists/qa_fetch_pacer_test.rb \
  test/services/resource_lists/offline_cached_page_audit_test.rb \
  test/services/statements/default_language_shared_source_selection_test.rb \
  test/services/resource_lists/danse_danse_virgin_copy_lifecycle_test.rb \
  test/services/websites/create_test_copy_test.rb
