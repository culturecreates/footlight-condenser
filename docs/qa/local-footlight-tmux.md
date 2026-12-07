# Local Footlight tmux development stack

The sourceable Bash helper at script/footlight-dev-shell.sh defines cui, wui, flup, flstop and flrestart. It starts an isolated local stack with Condenser, Sidekiq, Console, Wringer and a dedicated AOF-persistent QA Redis. This is a development helper, not a deployment script. It never creates/resets databases or runs migrations automatically.

## Setup

1. Make or update .condenser.local in the footlight-condenser checkout (Git already ignores it). Use .condenser.local.example as a starting point. Existing bin/condenser reads exactly this file; do not introduce another .env.local.
2. Set CONDENSER_DB to the intended local QA database, CONDENSER_PGHOST to the PostgreSQL socket, and CONDENSER_PGPORT to the correct port. Independently set FOOTLIGHT_WRINGER_DB, FOOTLIGHT_WRINGER_PGHOST, and FOOTLIGHT_WRINGER_PGPORT to the database/socket/port used by the Wringer server at localhost:3009; do not assume they are identical to Condenser. Set CONDENSER_RAILS_ENV=development for the tmux stack.
3. Add this one line to ~/.bashrc (adjust only the checkout path):

    source "$HOME/rails-upgrade/githubed/footlight-condenser/script/footlight-dev-shell.sh"

4. Reload ~/.bashrc or open a new shell. The tmux Condenser and Sidekiq windows start interactive Bash and therefore load the same functions.

Do not source .condenser.local directly from ~/.bashrc: the helper loads local settings when invoked, preventing accidental database environment leakage into other projects.

## Commands

| Command | Behavior |
| --- | --- |
| cui dev | Run Condenser Rails server + JS watcher on selected database |
| cui runner 'puts Website.count' | Run a Rails command against selected database |
| cui db:migrate:status | Check schema state on selected database |
| cui sidekiq | Start Sidekiq using the identical DB and QA Redis connection |
| wui runner 'puts Website.count' | Run Wringer Rails 5.2 against its explicitly selected database from any current directory |
| wui server -b 127.0.0.1 -p 3009 | Start Wringer using that exact database; also used by the tmux Wringer window |
| flup | Start or reattach the tmux-managed ecosystem |
| flrestart / flrestart --condenser | Restart only Condenser, preserving other windows and Redis |
| flrestart --sidekiq | Prompt before restarting potentially busy Sidekiq |
| flrestart --console / --wringer | Restart one other application |
| flstop | Stop app windows and dedicated QA Redis; do not stop ordinary Redis |

The configured Condenser PostgreSQL socket/port applies to Condenser and Sidekiq; Wringer uses its own separately configured connection and the `wui` wrapper from any working directory (including the Condenser checkout). The wrapper changes directories inside a subshell, clears inherited DB selectors, sets DATABASE_URL and disables Spring to avoid reusing an old DB connection. Its safety checks reject production/test database names. The Wringer server started by `flup` uses `wui` too. Console retains its own startup/configuration. Separate Console and Wringer roots, Ruby versions and server ports can also be configured in .condenser.local.

The helper binds the QA Redis to 127.0.0.1, and stores its append-only files under FOOTLIGHT_QA_REDIS_DIR (in repository tmp/ by default). Ordinary Redis on port 6379 is separate and remains running when flstop completes. If the QA port is already occupied without an existing tmux session, flup refuses to adopt that server.

flrestart first sends Ctrl-C to the targeted pane, briefly allows Foreman or Rails to shut down, then uses tmux respawn-window -k to rerun the original window command. The last action is a forced respawn: after a crash or complex child process tree, inspect the pane and network ports for lingering child processes. Sidekiq jobs may be interrupted; an explicit confirmation is required.

## Safety and maintenance

- Do not use the stack against production or staging database credentials.
- Do not commit .condenser.local or real credentials, database names or host-specific paths.
- Rails tests must run through the existing branch-safe isolated test runner, not the development cui functions. bin/condenser separately enforces *_test names for a test Rails environment.
- No SSH, deployment, publication, destructive DB operations or background autostarts are performed by sourcing the helper.
- After pulling a helper update, reload ~/.bashrc in your active shell. New tmux windows read the new functions; already running panes retain their existing process command until restarted.

## Confirm the Wringer database before reading HTML

Run `wui` from the Condenser checkout or any other directory; it locates the configured Wringer checkout automatically. The selected database is independent of Condenser's database. For Wringer's Rails 5.2 use `connection_pool.spec.config`, not the newer `connection_pool.db_config` API:

```bash
wui runner '
c = ActiveRecord::Base.connection
pp({
  rails_env: Rails.env,
  configured: c.pool.spec.config.slice(:database, :host, :port),
  actual_database: c.select_value("SELECT current_database()"),
  actual_server_port: c.select_value("SHOW port"),
  cached_webpages: Website.count
})
'
```

Verify the output against the running Wringer service before running any cache audit. This is a read-only database inspection; never call `/websites/wring` for no-fetch evidence collection. Updating the wrapper does not change an already-running Wringer process until its tmux window is restarted.
