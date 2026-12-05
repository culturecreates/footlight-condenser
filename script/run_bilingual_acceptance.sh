#!/usr/bin/env bash
# One offline entry point. Exit 0 PASS, 1 FAIL, 2 INCONCLUSIVE/input blocker.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
umask 077
export BILINGUAL_ACCEPTANCE_COMMIT="$(git rev-parse HEAD)"
if [[ -n "$(git status --porcelain)" ]]; then
  export BILINGUAL_ACCEPTANCE_DIRTY=true
else
  export BILINGUAL_ACCEPTANCE_DIRTY=false
fi
exec bundle exec ruby script/bilingual_acceptance.rb "$@"
