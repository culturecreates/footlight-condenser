#!/usr/bin/env bash
# No Rails, databases, Redis or real tmux processes are started by these tests.
set -euo pipefail

helper="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/footlight-dev-shell.sh"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
original="$scratch/footlight-condenser"
alternate="$scratch/condenser phase2"
outside="$scratch/wringer"
mkdir -p "$outside"

for root in "$original" "$alternate"; do
  mkdir -p "$root/bin" "$root/script" "$root/subdir"
  git init -q "$root"
  touch "$root/bin/condenser"
  cp "$helper" "$root/script/footlight-dev-shell.sh"
  cat > "$root/.condenser.local" <<EOF
CONDENSER_DB="$(basename "$root" | tr ' ' '_')_dev"
FOOTLIGHT_WRINGER_DB=wringer_dev
FOOTLIGHT_QA_REDIS_PORT=6391
FOOTLIGHT_TMUX_SESSION=footlight
FOOTLIGHT_CONSOLE_ROOT="$outside"
FOOTLIGHT_WRINGER_ROOT="$outside"
EOF
done

unset FOOTLIGHT_CONDENSER_ROOT
# Mimic ~/.bashrc sourcing the original clone.
source "$original/script/footlight-dev-shell.sh"

assert_eq() {
  [[ "$1" == "$2" ]] || { printf 'Expected %s, got %s\n' "$1" "$2" >&2; exit 1; }
}

cd "$alternate/subdir"
assert_eq "$alternate" "$(_footlight_repo_root)"
assert_eq "$original" "$(FOOTLIGHT_CONDENSER_ROOT="$original" _footlight_repo_root)"
assert_eq condenser_phase2_dev "$( _footlight_load_config && printf '%s' "$CONDENSER_DB" )"
cd "$outside"
assert_eq "$original" "$(_footlight_repo_root)"
assert_eq "$alternate" "$(FOOTLIGHT_CONDENSER_ROOT="$alternate" _footlight_repo_root)"
if FOOTLIGHT_CONDENSER_ROOT="$outside" _footlight_repo_root 2>/dev/null; then
  echo "Invalid explicit repository was accepted" >&2; exit 1
fi

# Check the generated command with a space in the checkout path. Its inner
# shell must override an inherited root and load the alternate helper.
command="$(_footlight_tmux_command "$alternate" 'printf "%s" "$(_footlight_repo_root)"; exit')"
eval "set -- $command"
assert_eq bash "$1"
assert_eq -ic "$2"
assert_eq "$alternate" "$(FOOTLIGHT_CONDENSER_ROOT="$original" bash -c "$3")"

# Mock tmux and Redis entirely; the log detects unexpected side effects.
log="$scratch/tmux.log"
redis_started="$scratch/redis-started"
mode=bound
bound="$original"
legacy_path="$original"
tmux() {
  printf '%s\t' "$@" >> "$log"
  printf '\n' >> "$log"
  case "$1" in
    has-session) [[ "$mode" != fresh ]] ;;
    show-environment)
      [[ "$mode" == bound ]] || return 1
      printf 'FOOTLIGHT_CONDENSER_ROOT=%s\n' "$bound" ;;
    display-message) printf '%s\n' "$legacy_path" ;;
    list-windows) printf '%s\n' condenser sidekiq console wringer ;;
    new-window)
      if [[ " $* " == *" -n redis-qa "* ]]; then touch "$redis_started"; fi ;;
    *) return 0 ;;
  esac
}
redis-cli() {
  if [[ "$1" == ping || -f "$redis_started" ]]; then printf 'PONG\n'; else return 1; fi
}
sleep() { :; }

cd "$alternate"
: > "$log"
if flup 2>/dev/null || flrestart --condenser 2>/dev/null || flstop 2>/dev/null; then
  echo "Cross-checkout tmux operation was accepted" >&2; exit 1
fi
if grep -Eq '^(attach|send-keys|respawn-window|kill-session|new-session)' "$log"; then
  echo "Cross-checkout tmux operation had side effects" >&2; exit 1
fi

mode=legacy
if _footlight_require_session_root footlight "$alternate" 2>/dev/null; then
  echo "Foreign legacy session was accepted" >&2; exit 1
fi
legacy_path="$alternate"
_footlight_require_session_root footlight "$alternate"

mode=bound
bound="$alternate"
: > "$log"
flup
grep -q '^attach' "$log"
flrestart --condenser
grep -q '^respawn-window' "$log"

mode=fresh
: > "$log"
flup
grep -F -- "FOOTLIGHT_CONDENSER_ROOT=$alternate" "$log"
grep -F -- "$alternate" "$log" | grep -q '^new-session'
for window in condenser sidekiq wringer; do
  grep -F -- $'\t-n\t'"$window"$'\t' "$log" | grep -q 'FOOTLIGHT_CONDENSER_ROOT'
done

echo "Footlight shell checkout and session isolation tests passed."
