#!/usr/bin/env bash
# Source from ~/.bashrc; do not execute as a standalone script.
# Machine-specific values belong in the gitignored .condenser.local.

_footlight_repo_root() {
  local root
  if [[ -n "${FOOTLIGHT_CONDENSER_ROOT:-}" ]]; then
    root="$FOOTLIGHT_CONDENSER_ROOT"
  elif root="$(git rev-parse --show-toplevel 2>/dev/null)" &&
       [[ -f "$root/bin/condenser" && -f "$root/script/footlight-dev-shell.sh" ]]; then
    : # Prefer the Condenser checkout containing the working directory.
  else
    root="$(dirname -- "${BASH_SOURCE[0]}")/.."
  fi
  root="$(cd -- "$root" && pwd -P)" || return 1
  [[ -f "$root/bin/condenser" && -f "$root/script/footlight-dev-shell.sh" ]] || {
    echo "Not a Condenser checkout: $root" >&2
    return 1
  }
  printf '%s\n' "$root"
}

_footlight_load_config() {
  local root
  root="$(_footlight_repo_root)" || return 1
  if [[ -f "$root/.condenser.local" ]]; then
    # This file is user-owned shell configuration, also read by bin/condenser.
    source "$root/.condenser.local"
  fi
  : "${CONDENSER_DB:=}"
  : "${CONDENSER_PGHOST:=/var/run/postgresql}"
  : "${CONDENSER_PGPORT:=5432}"
  : "${CONDENSER_RAILS_ENV:=development}"
  : "${FOOTLIGHT_TMUX_SESSION:=footlight}"
  : "${FOOTLIGHT_QA_REDIS_PORT:=6380}"
  : "${FOOTLIGHT_QA_REDIS_DB:=0}"
  : "${FOOTLIGHT_QA_REDIS_DIR:=$root/tmp/redis-pda-qa}"
  : "${FOOTLIGHT_CONSOLE_ROOT:=$HOME/footlight-console}"
  : "${FOOTLIGHT_WRINGER_ROOT:=$HOME/footlight-wringer}"
  : "${FOOTLIGHT_WRINGER_DB:=}"
  : "${FOOTLIGHT_WRINGER_PGHOST:=/var/run/postgresql}"
  : "${FOOTLIGHT_WRINGER_PGPORT:=5432}"
  : "${FOOTLIGHT_CONSOLE_RUBY:=3.1.2}"
  : "${FOOTLIGHT_WRINGER_RUBY:=3.2.0}"
  : "${FOOTLIGHT_CONSOLE_PORT:=3001}"
  : "${FOOTLIGHT_WRINGER_PORT:=3009}"
  : "${FOOTLIGHT_RESTART_GRACE_SECONDS:=2}"

  [[ "$CONDENSER_PGPORT" =~ ^[0-9]+$ && "$FOOTLIGHT_WRINGER_PGPORT" =~ ^[0-9]+$ && "$FOOTLIGHT_QA_REDIS_PORT" =~ ^[0-9]+$ && "$FOOTLIGHT_QA_REDIS_DB" =~ ^[0-9]+$ ]] || {
    echo "Invalid PostgreSQL/QA Redis port or database number." >&2
    return 2
  }
  [[ "$CONDENSER_RAILS_ENV" == development ]] || {
    echo "Footlight development tmux helpers require CONDENSER_RAILS_ENV=development." >&2
    return 2
  }
  [[ -n "$CONDENSER_DB" ]] || {
    echo "Set CONDENSER_DB in $root/.condenser.local (see the example file)." >&2
    return 2
  }
}

# Condenser commands use the same DB/socket as its Sidekiq worker.
cui() (
  local root redis_url
  root="$(_footlight_repo_root)" || return 1
  cd "$root" || return 1
  _footlight_load_config || return
  redis_url="redis://127.0.0.1:${FOOTLIGHT_QA_REDIS_PORT}/${FOOTLIGHT_QA_REDIS_DB}"

  local -a environment=(
    -u PGHOSTADDR -u PGSERVICE -u PGSERVICEFILE
    -u PGUSER -u PGDATABASE -u PGOPTIONS
    -u DATABASE_URL -u TEST_DATABASE_URL
    -u FOOTLIGHT_CONDENSER_DB_DEV -u FOOTLIGHT_CONDENSER_DB_TEST
    -u 'FOOTLIGHT-CONDENSER-DB_DEV' -u 'FOOTLIGHT-CONDENSER-DB_TEST'
    RAILS_ENV=development
    FOOTLIGHT_CONDENSER_DB_DEV="$CONDENSER_DB"
    CONDENSER_DEV_SIDEKIQ=1
    PGHOST="$CONDENSER_PGHOST"
    PGPORT="$CONDENSER_PGPORT"
    REDIS_URL="$redis_url"
  )

  if [[ "${1:-}" == sidekiq ]]; then
    shift
    env "${environment[@]}" bundle exec sidekiq -q default "$@"
  else
    env "${environment[@]}" bin/condenser \
      --db "$CONDENSER_DB" --rails-env development \
      --pghost "$CONDENSER_PGHOST" --pgport "$CONDENSER_PGPORT" "$@"
  fi
)

# Wringer has its own PostgreSQL database. Pin it explicitly instead of
# relying on database.yml defaults or inherited shell variables. Work from
# any directory: this subshell changes to the configured Wringer checkout.
wui() (
  local db host port
  _footlight_load_config || return
  db="$FOOTLIGHT_WRINGER_DB"
  host="$FOOTLIGHT_WRINGER_PGHOST"
  port="$FOOTLIGHT_WRINGER_PGPORT"

  [[ "$db" =~ ^[a-zA-Z0-9_-]+$ && "$db" != *production* && "$db" != *test* &&
     "$host" == /* && "$port" =~ ^[0-9]+$ ]] || {
    echo "Configure a non-production, non-test FOOTLIGHT_WRINGER_DB, PostgreSQL socket and port in .condenser.local." >&2
    return 2
  }
  [[ -d "$FOOTLIGHT_WRINGER_ROOT" ]] || {
    echo "Wringer checkout not found: $FOOTLIGHT_WRINGER_ROOT" >&2
    return 2
  }
  cd "$FOOTLIGHT_WRINGER_ROOT" || return

  printf 'Wringer: env=development db=%s host=%s port=%s command=%s\n' \
    "$db" "$host" "$port" "${1:-none}"
  local -a environment=(
    -u PGHOSTADDR -u PGSERVICE -u PGSERVICEFILE
    -u PGUSER -u PGDATABASE -u PGOPTIONS
    -u DATABASE_URL -u TEST_DATABASE_URL
    RAILS_ENV=development
    DISABLE_SPRING=1
    PGHOST="$host"
    PGPORT="$port"
    DATABASE_URL="postgresql:///$db?host=$host&port=$port"
  )
  env "${environment[@]}" mise exec "ruby@$FOOTLIGHT_WRINGER_RUBY" -- bundle exec rails "$@"
)

# Use the selected checkout's helpers even if ~/.bashrc sources another clone.
_footlight_tmux_command() {
  local root="$1" command="$2" inner
  printf -v inner 'export FOOTLIGHT_CONDENSER_ROOT=%q; source %q || exit 1; %s; exec bash' \
    "$root" "$root/script/footlight-dev-shell.sh" "$command"
  printf 'bash -ic %q' "$inner"
}

# A shared tmux session name must not grant access to a different checkout.
_footlight_require_session_root() {
  local session="$1" root="$2" binding window path
  if binding="$(tmux show-environment -t "=$session" FOOTLIGHT_CONDENSER_ROOT 2>/dev/null)"; then
    [[ "$binding" == "FOOTLIGHT_CONDENSER_ROOT=$root" ]] && return 0
  else
    # Legacy sessions have no explicit binding. Accept only if all the
    # Condenser-related panes independently identify the same checkout.
    for window in control condenser sidekiq; do
      path="$(tmux display-message -p -t "$session:$window" '#{pane_current_path}' 2>/dev/null)" || break
      [[ "$path" == "$root" ]] || break
      [[ "$window" == sidekiq ]] && return 0
    done
  fi
  echo "tmux session '$session' belongs to a different or unidentified Condenser checkout." >&2
  echo "Requested: $root. Stop the existing stack from its own checkout first." >&2
  return 1
}

# Launch the full local stack in independent tmux windows. Reattach if present.
flup() (
  local root session qa_port qa_dir redis_command console_cmd wringer_cmd
  root="$(_footlight_repo_root)" || return 1
  cd "$root" || return 1
  _footlight_load_config || return
  [[ -n "$FOOTLIGHT_WRINGER_DB" ]] || { echo "Set FOOTLIGHT_WRINGER_DB in .condenser.local before starting the stack." >&2; return 2; }
  session="$FOOTLIGHT_TMUX_SESSION"
  qa_port="$FOOTLIGHT_QA_REDIS_PORT"
  qa_dir="$FOOTLIGHT_QA_REDIS_DIR"
  [[ "$qa_dir" == /* ]] || qa_dir="$root/$qa_dir"

  if tmux has-session -t "=$session" 2>/dev/null; then
    _footlight_require_session_root "$session" "$root" || return 1
    tmux attach -t "$session"
    return
  fi

  # Console/Wringer use the ordinary Redis; Condenser/Sidekiq use QA Redis.
  if ! redis-cli ping 2>/dev/null | grep -qx PONG; then
    sudo service redis-server start || return 1
  fi
  if redis-cli -p "$qa_port" ping 2>/dev/null | grep -qx PONG; then
    echo "QA Redis port $qa_port is already occupied; not starting a second instance." >&2
    return 1
  fi
  mkdir -p "$qa_dir" || return 1

  printf 'Condenser: checkout=%s db=%s pgport=%s redis=%s session=%s\n' \
    "$root" "$CONDENSER_DB" "$CONDENSER_PGPORT" "$qa_port" "$session"
  tmux new-session -d -s "$session" -n control -c "$root" \
    -e "FOOTLIGHT_CONDENSER_ROOT=$root" || return 1
  printf -v redis_command 'redis-server --bind 127.0.0.1 --port %q --protected-mode yes --save %q --appendonly yes --dir %q; echo "QA Redis exited"; exec bash' "$qa_port" '' "$qa_dir"
  tmux new-window -t "$session" -n redis-qa -c "$root" "$redis_command" || return 1

  local i
  for ((i=0; i<40; i++)); do
    redis-cli -p "$qa_port" ping 2>/dev/null | grep -qx PONG && break
    sleep 0.25
  done
  if ! redis-cli -p "$qa_port" ping 2>/dev/null | grep -qx PONG; then
    echo "QA Redis failed to start." >&2
    tmux capture-pane -pt "$session:redis-qa" -S -30 >&2 || true
    tmux kill-session -t "$session" || true
    return 1
  fi

  # Explicitly bind each interactive shell to the selected checkout.
  tmux new-window -t "$session" -n condenser -c "$root" \
    "$(_footlight_tmux_command "$root" 'cui dev; echo "Condenser exited"')" || return 1
  tmux new-window -t "$session" -n sidekiq -c "$root" \
    "$(_footlight_tmux_command "$root" 'cui sidekiq; echo "Sidekiq exited"')" || return 1

  # Quote configurable values before embedding them in tmux shell commands.
  printf -v console_cmd 'mise exec ruby@%q -- bundle exec rails server -b 127.0.0.1 -p %q; echo "Console exited ($?)"; exec bash' "$FOOTLIGHT_CONSOLE_RUBY" "$FOOTLIGHT_CONSOLE_PORT"
  wringer_cmd="$(_footlight_tmux_command "$root" "wui server -b 127.0.0.1 -p $FOOTLIGHT_WRINGER_PORT; echo 'Wringer exited'")"
  tmux new-window -t "$session" -n console -c "$FOOTLIGHT_CONSOLE_ROOT" "$console_cmd" || return 1
  tmux new-window -t "$session" -n wringer -c "$FOOTLIGHT_WRINGER_ROOT" "$wringer_cmd" || return 1

  tmux select-window -t "$session:condenser"
  tmux attach -t "$session"
)

# Restart one tmux window; leave QA Redis and the other services untouched.
flrestart() (
  local root session window answer
  root="$(_footlight_repo_root)" || return 1
  _footlight_load_config || return
  session="$FOOTLIGHT_TMUX_SESSION"
  case "${1:---condenser}" in
    --condenser) window=condenser ;;
    --sidekiq) window=sidekiq ;;
    --console) window=console ;;
    --wringer) window=wringer ;;
    *) echo 'Usage: flrestart [--condenser|--sidekiq|--console|--wringer]' >&2; return 2 ;;
  esac
  if ! tmux has-session -t "=$session" 2>/dev/null; then
    echo 'Footlight is not running. Use flup first.' >&2
    return 1
  fi
  _footlight_require_session_root "$session" "$root" || return 1
  if ! tmux list-windows -t "$session" -F '#{window_name}' | grep -Fxq "$window"; then
    echo "Window '$window' does not exist." >&2
    return 1
  fi
  if [[ "$window" == sidekiq ]]; then
    echo 'Sidekiq may be processing jobs. Restarting can interrupt active work.' >&2
    read -r -p 'Restart Sidekiq? [y/N] ' answer
    [[ "$answer" =~ ^[Yy]$ ]] || return 1
  fi

  # Preflight Wringer configuration BEFORE interrupting the running server.
  local restart_cmd=""
  if [[ "$window" == wringer ]]; then
    # Old tmux sessions may retain a pre-wui Rails command. Supply a fresh
    # command so --wringer actually applies the selected database settings.
    [[ "$FOOTLIGHT_WRINGER_DB" =~ ^[a-zA-Z0-9_-]+$ &&
       "$FOOTLIGHT_WRINGER_DB" != *production* && "$FOOTLIGHT_WRINGER_DB" != *test* &&
       "$FOOTLIGHT_WRINGER_PGHOST" == /* && "$FOOTLIGHT_WRINGER_PGPORT" =~ ^[0-9]+$ &&
       -d "$FOOTLIGHT_WRINGER_ROOT" ]] || {
      echo "Configure a safe Wringer database, socket, port and checkout in .condenser.local before restarting." >&2
      return 2
    }
    restart_cmd="$(_footlight_tmux_command "$root" "wui server -b 127.0.0.1 -p $FOOTLIGHT_WRINGER_PORT; echo 'Wringer exited'")"
  elif [[ "$window" == condenser ]]; then
    restart_cmd="$(_footlight_tmux_command "$root" 'cui dev; echo "Condenser exited"')"
  elif [[ "$window" == sidekiq ]]; then
    restart_cmd="$(_footlight_tmux_command "$root" 'cui sidekiq; echo "Sidekiq exited"')"
  fi
  # Graceful interrupt gives Foreman/Rails a chance to stop child processes.
  tmux send-keys -t "$session:$window" C-c || return 1
  sleep "$FOOTLIGHT_RESTART_GRACE_SECONDS"
  if [[ -n "$restart_cmd" ]]; then
    tmux respawn-window -k -t "$session:$window" "$restart_cmd" || return 1
  else
    tmux respawn-window -k -t "$session:$window" || return 1
  fi
  echo "Restarted $window in tmux session $session."
)

# Stop app services and only the dedicated QA Redis, leaving normal Redis alone.
flstop() (
  local root session window
  root="$(_footlight_repo_root)" || return 1
  _footlight_load_config || return
  session="$FOOTLIGHT_TMUX_SESSION"
  if ! tmux has-session -t "=$session" 2>/dev/null; then
    echo 'Footlight is not running.'
    return 0
  fi
  _footlight_require_session_root "$session" "$root" || return 1
  for window in sidekiq condenser console wringer; do
    tmux send-keys -t "$session:$window" C-c 2>/dev/null || true
  done
  sleep 3
  if redis-cli -p "$FOOTLIGHT_QA_REDIS_PORT" ping 2>/dev/null | grep -qx PONG; then
    redis-cli -p "$FOOTLIGHT_QA_REDIS_PORT" shutdown || true
  fi
  tmux kill-session -t "$session"
  echo 'Footlight stopped.'
)
