# claude-mux — Claude Code Multiplexer: Implementation Spec

## Overview

A shell script and macOS LaunchAgent that automatically creates and maintains persistent Claude Code sessions in tmux for every project directory under `BASE_DIR` (default `~/Claude`).

## Design Principles

claude-mux is infrastructure, not a framework. It keeps Claude Code sessions alive in tmux and gets out of the way. Everything else follows from that:

- **Lean over featureful.** A new feature must justify its weight. If Claude Code already handles something, don't duplicate it. If tmux already handles something, don't wrap it.
- **Support, don't impose.** Never force assumptions, paradigms, or methodology on the user. Claude Code has its own workflows -- claude-mux exists to make them persistent and accessible, not to replace or reshape them.
- **Conversational first.** The primary interface is natural language within a session. CLI flags exist for automation and scripting; the typical user should rarely need them.
- **Eliminate complexity, don't relocate it.** Every abstraction must remove more burden than it introduces. If a feature requires the user to learn claude-mux-specific concepts to use Claude Code, it's doing more harm than good.

## Relationship to the orchestrator project (ownership boundary)

claude-mux coordinates with a separate **orchestrator** project (a home coordination/observability plane: dashboard, briefing, alerts, action queue). A boundary keeps responsibilities from re-blurring (decided 2026-08-09):

- **Lifecycle** (session start/stop/restart/persistence/naming) = **claude-mux**.
- **Transport** (session-to-session messaging) = **native Claude Code cross-session messaging**, not a claude-mux mechanism.
- **Durable state + the coordination views** (dashboard, briefing, alerts, action queue) = **orchestrator**.

Corollaries: capability/purpose metadata lives in the orchestrator's store, not a claude-mux file (no `.claudemux-card.json`); claude-mux exposes only lifecycle-domain primitives the orchestrator consumes -- the `--name` invariant (see Session Name Sanitization), a `.claudemux-id` identity anchor, and a `-l --json` liveness feed. Standing rule: when Claude Code ships a primitive that supersedes an internal mechanism, migrate to it and mark the internal one superseded (native cross-session messaging superseding the planned inter-agent messaging is the first case).

## Security Context

claude-mux is a single-user tool installed and run by the user on their own account. All managed directories, config files, SSH keys, and templates are owned by that user. The relevant threat model is accidental footguns (e.g. path traversal in user-supplied arguments), not multi-user or adversarial scenarios. Hardening that assumes an untrusted operator or attacker-controlled config is out of scope.

## Directory Structure (Expected)

Projects are discovered by the presence of a `.claude/` directory, at any depth under BASE_DIR:

```
~/Claude/                          ← BASE_DIR (configurable)
├── work/
│   ├── project-a/                 ← ✓ has .claude/ — managed
│   │   └── .claude/
│   ├── project-b/                 ← ✓ has .claude/ — managed
│   │   └── .claude/
│   └── -archived/                 ← ✗ excluded (starts with -)
├── personal/
│   ├── project-c/                 ← ✓ has .claude/ — managed
│   │   └── .claude/
│   └── project-d/                 ← ✗ no .claude/ — not a project
├── deep/nested/project/           ← ✓ found at any depth
│   └── .claude/
└── ignored/                       ← ✗ excluded (.claudemux-ignore)
    ├── .claude/
    └── .claudemux-ignore
```

Exclusion rules: hidden directories (`.`-prefixed) are pruned from search. A directory whose name starts with an `IGNORE_PATH_PREFIXES` character (default `-`) is pruned with everything below it; the AGENTS.md migration scans use the same rule. The scan start (`BASE_DIR`) is never pruned by its own name. Directories containing `.claudemux-ignore` are skipped. The legacy `.ignore-claudemux` filename is also respected for backwards compatibility. A directory whose name starts with `_` is skipped when its parent holds `.claudemux-name-prefix`.

Session names: `session_name_for_dir()` is the one place a folder becomes a session name. It returns `home` for `BASE_DIR`, otherwise `sanitize_session_name(prefix + basename)`, where the prefix comes from the nearest `.claudemux-name-prefix` between the project's physical parent and the physical `BASE_DIR`. A folder outside `BASE_DIR` gets no prefix.

## Deliverables

1. `claude-mux` — main script, installed to a bin directory in `$PATH` by `install.sh`
2. `install.sh` — installer: works as both `./install.sh` (local clone) and `curl -fsSL .../install.sh | bash` (curl pipe). Detects curl-pipe vs local clone by checking whether a sibling `claude-mux` binary exists; if not, downloads it from GitHub releases. Adds binary to `~/bin`, updates `PATH`, then delegates to `claude-mux --install`. On Linux, auto-adds `--no-launchagent`.
3. `config.example` — example user config file
4. `README.md` — user-facing documentation (canonical English source)
5. `translations/README.*.md` — translated READMEs (`es`, `fr`, `de`, `pt-BR`, `ja`, `ko`, `it`, `ru`, `zh-CN`, `he`, `ar`, `hi`). Must be kept in sync with `README.md`; update or flag for re-translation whenever `README.md` is modified.

Note: `com.user.claude-mux.plist` was removed from the repo in v1.8.0. The plist is now generated by `generate_plist()` inside the script and written during `claude-mux --install`.

## Build / Source Layout

`claude-mux` is a **generated, committed artifact**. The source of truth is `src/*.sh`: 14 ordered fragments that `make build` concatenates (`cat`) into the single `claude-mux` file that curl and Homebrew fetch. The build is a pure `cat` of an explicit, ordered file list, so the output is **byte-identical** to hand-maintaining the one file would be.

**Why ordered slices, not topical modules.** The script has no `set -euo pipefail` and runs **top-to-bottom with imperative blocks interleaved between function definitions**: flag parsing consumes `$@` early, user-config sourcing must land *after* the defaults it overrides, validation must precede dispatch, and the terminal `case "$COMMAND"` must run last. Execution order is therefore load-bearing, so the fragments must be **contiguous ordered slices** of the original file concatenated in a fixed order. They cannot be re-grouped by topic. The upside: the split is byte-exact and trivially verifiable (`cat` of an exact partition reproduces the input).

| Module | Contents |
|---|---|
| `src/00-defaults.sh` | shebang, `VERSION`, default config-var declarations |
| `src/10-flags.sh` | flag-parsing loop + `guide`/`echo_hint`/`commands_help`/`config_help` |
| `src/20-config.sh` | legacy `--tipotd` no-op, user-config sourcing + auto-migration, constants, once-only `MULTI_CODER_FILES`/`--no-multi-coder` deprecation warning |
| `src/30-helpers.sh` | general helpers (`migration_lock_active`, `agents_md_supported`/`agents_md_path_clear`/`agents_md_in_walkup`, `check_for_update`, `do_update`, `get_version_prompt_lines`, `build_system_prompt`, ...) |
| `src/35-validate-deps.sh` | attach helper, validate `-d`/`-n`, dependency check, managed-session names |
| `src/40-shutdown.sh` | shutdown functions |
| `src/50-restore-state.sh` | restore-state bookkeeping (`restore_state_*`, `should_be_alive`, `poll_until_ready`) |
| `src/55-session-launch.sh` | `await_ready_handshake`, `restart_caller_in_place`, `restart_sessions_in`, `create_claude_session` |
| `src/60-discovery.sh` | migrate stray sessions, discover projects, ensure base dir |
| `src/65-agents-md-migration.sh` | `--migrate-agents-md`: `migrate_agents_md`, the `am_*` scan/classify/lock/manifest/op helpers, `agents_md_drift_notice` |
| `src/70-start-launch.sh` | `start_sessions`, `launch_single_session` (both call `build_system_prompt`, defined in `30-helpers`) |
| `src/75-tip-notices.sh` | `tip_of_day`, `detect_claude_upgrade`, `on_prompt`, `on_compact`, update-check machinery |
| `src/80-templates-restore.sh` | `list_templates`, `apply_template`, `autorestore_walk`, `autolaunch_dispatch` |
| `src/90-dispatch.sh` | `check_for_update` call, first-run guard `case`, terminal dispatch `case` |

Module numbers leave gaps (`00/10/20...`) so future inserts don't force a renumber. The shebang lives only as line 1 of `00-defaults.sh`; the other fragments are headerless (adding a per-fragment shellcheck header would inject bytes and break byte-identity, so it is deliberately omitted — shellcheck runs on the **built** file, where cross-fragment references resolve).

**Build targets** (`Makefile`): `make build` (cat → `claude-mux`, `chmod +x`), `make check` (`build` + `check-codemap` + `check-features-index` + `git diff --exit-code claude-mux`, the drift guard), `make lint` (`bash -n` + shellcheck on the built file), `make smoke` (read-only commands).

**Generated doc indexes** (same generate-then-guard pattern as `claude-mux`; see `dev/features/make-codemap.md`): two committed files are produced from source and guarded against drift, so a structural fact can never be mistyped by hand (this closed a real incident where `build_system_prompt` was hand-mislabeled to module `70` instead of `30` and the error propagated across 5 docs).
- `make codemap` → `dev/CODEMAP.index.md`: every `^funcname()` in `src/*.sh` mapped to `module:within-module-line`. Iterates the explicit `$(MODULES)` (passed as args, never a glob) so a stray `src/` file can't reorder it. `dev/CODEMAP.md` keeps the prose (purposes, dispatch table, config vars); the location index is generated.
- `make features-index` → `dev/features/INDEX.md`: the build queue, projected from each feature doc's `kind:`/`lifecycle:` frontmatter (FAIL on a missing/unknown value for a `kind: feature` doc; `kind: investigation` and `*-tests.md` excluded). Unlike the codemap index this projects author-asserted opinion, not ground truth — it guards only "INDEX.md matches the frontmatter."
- Guarded by `check-codemap` / `check-features-index` (folded into `make check`), the pre-commit hook (runs the index checks **unconditionally**), and CI (`make check`).

**Drift guard (the real risk: `src/` and the committed `claude-mux` diverging).** Adopted together, not pick-one:
1. `make check` in CI on every PR (catches "edited `src/`, forgot `make build`").
2. **Mandatory pre-commit hook** at `.githooks/pre-commit` (`git config core.hooksPath .githooks`): runs `make check`, refusing a commit where `claude-mux`, `dev/CODEMAP.index.md`, or `dev/features/INDEX.md` doesn't match a fresh build — the only thing that reliably catches a direct artifact/index edit (or a frontmatter-only change) at commit time. The index checks run unconditionally (not gated on staged paths), so a lone hand-edit of a generated index can't slip past.
3. CLAUDE.md doc rule: edit `src/`, never `claude-mux` directly.
4. `.gitattributes` marks `claude-mux linguist-generated=true`; conflicts in it are resolved by rebuilding from `src/`, never hand-merged.
5. Release gate: `make check` must pass clean immediately before `git tag`, so a release can never tag a stale artifact.

The split is behavior-preserving by construction; it changes no feature, flag, config, or injection. It does not ship `src/` to users — only the committed single-file `claude-mux` is fetched at install.

## User Configuration: ~/.claude-mux/config

`~/.claude-mux/config` is created by `claude-mux --install`. If a command requiring config is run before setup, the script prompts to run setup (TTY) or exits with a hint (non-TTY). Users edit the file to override defaults without touching the script.

### Settings

| Variable | Default | Description |
|----------|---------|-------------|
| `BASE_DIR` | `$HOME/Claude` | Root directory to scan for Claude projects (directories containing `.claude/`) |
| `IGNORE_PATH_PREFIXES` | `-` | Folder-name prefix characters pruned, with their subtrees, from project discovery and the AGENTS.md migration scans. The value is the whole list; `""` prunes none. Validated at config load against `^[-_~@#+=%^,]*$`, because each character becomes a `find -name 'c*'` argument. |
| `LOG_DIR` | `$HOME/Library/Logs` | Directory for the `claude-mux.log` file |
| `DEFAULT_PERMISSION_MODE` | `auto` | Set `permissions.defaultMode` in `.claude/settings.local.json` per project. Valid: `""` (disabled), `default`, `acceptEdits`, `plan`, `auto`, `dontAsk`, `bypassPermissions` |
| `TEMPLATES_DIR` | `$HOME/.claude-mux/templates` | Directory containing instructions-file template files (written as AGENTS.md when supported, else CLAUDE.md) |
| `DEFAULT_TEMPLATE` | `default.md` | Default template applied to new projects (`-n`). Set to `""` to disable. |
| `MULTI_CODER_FILES` | `""` (**deprecated, ignored**) | Accepted no-op since 2.4.0: claude-mux no longer creates AGENTS.md/GEMINI.md symlinks. Once-only warning; removal in a later minor. The `--no-multi-coder` flag is likewise a no-op. |
| `SLEEP_BETWEEN` | `5` | Seconds between session launches when `-a` is used |
| `LAUNCHAGENT_MODE` | `home` | LaunchAgent at-login behavior: `none` or `home` (single protected session in `$BASE_DIR`). Legacy `LAUNCHAGENT_ENABLED=true` is treated as `home` (previously `batch`, removed). |
| `HOME_SESSION_MODEL` | `sonnet` | Model for the home session — any model alias or ID `claude --model` accepts (e.g. `sonnet`, `haiku`, `opus`, or a full ID like `claude-opus-4-8`). Pass-through: claude-mux only format-checks it to a shell-safe token (`^[A-Za-z0-9._][A-Za-z0-9._-]*$`, no leading dash) and lets `claude` validate which models exist. A bare family alias or full `claude-…` ID works; a versioned shorthand like `opus-4-8` does **not** (config values aren't normalized — that only happens for the conversational `/model` trigger). Empty inherits Claude's default. |
| `AUTORESTORE` | `true` | Self-healing. When `true`, the LaunchAgent tick restores sessions that should be alive (carry a `.claudemux-running` marker) but whose Claude process has died, after a reboot or a mid-day crash. Markers are always written/removed; this flag only gates whether the tick acts. A clean in-pane `/exit` (or `--shutdown`) removes the marker so the session stays down. |
| `STAGGER_CONCURRENCY` | `3` | Max sessions the restore tick launches per `STARTING_WINDOW` (thundering-herd cap after a reboot). Mainly API-burst insurance; local cost per idle session is small. |
| `STARTING_WINDOW` | `90` | Window in seconds over which `STAGGER_CONCURRENCY` is counted, via each session's last restore-attempt timestamp in `~/.claude-mux/restore-state/`. |
| `TMUX_MOUSE` | `true` | Mouse support (scroll, select, resize) |
| `TMUX_HISTORY_LIMIT` | `50000` | Scrollback buffer size in lines |
| `TMUX_CLIPBOARD` | `true` | System clipboard integration via OSC 52 |
| `TMUX_DEFAULT_TERMINAL` | `tmux-256color` | Terminal type for color rendering |
| `TMUX_EXTENDED_KEYS` | `true` | Extended key sequences including Shift+Enter |
| `TMUX_ESCAPE_TIME` | `10` | Escape key delay in milliseconds |
| `TMUX_TITLE_FORMAT` | `#S` | Terminal/tab title format |
| `TMUX_MONITOR_ACTIVITY` | `true` | Activity notifications from other sessions |
| `TIP_OF_DAY` | `true` | Inject a tip once per day, in the `home` session only, via the `UserPromptSubmit` hook (`--on-prompt`), gated by the global `tip-state/tip.json` stamp (v2.0.15; was per-session before). The hook is registered when `TIP_OF_DAY` or `UPDATE_CHECK` is `true`, and removed only when both are `false`. `--tip` on demand always works regardless. |
| `TIP_MODE` | `daily` | `daily` picks the same tip all day via day-of-year hash. `random` picks a non-deterministic tip. |
| `UPDATE_CHECK` | `true` | Check GitHub releases for newer versions (cached daily). When `true`, a running session is notified in-conversation via the `--on-prompt` hook (persist-while-relevant since v2.0.10: re-injected every prompt while a newer version is cached, self-clearing when the user updates — no per-session throttle to burn) and the terminal prints a notice on interactive runs. Also keeps the on-prompt hook registered even when `TIP_OF_DAY` is `false`. |

The script sources `~/.claude-mux/config` after setting defaults, so any variable set in the config overrides the default. Tmux session options are applied via `apply_tmux_options()` after session creation.

## Script: claude-mux

### Requirements

- Bash (`/bin/bash`)
- `tmux` (resolved via `command -v tmux`, or `TMUX_BIN` config override)
- `claude` (resolved via `command -v claude`, or `CLAUDE_BIN` config override)
- Idempotent: safe to re-run; only creates sessions that don't already exist
- `--dry-run` flag: prints actions without executing (skips session migration)

### Environment

- PATH must include the directory containing tmux and claude (e.g. `/opt/homebrew/bin` on ARM Mac, `/usr/local/bin` on Intel Mac)
- HOME is inherited from the login session via LaunchAgent
- macOS (Apple Silicon or Intel)

### Startup Sequence

```
1. Set defaults (BASE_DIR, LOG_DIR, DEFAULT_PERMISSION_MODE)
2. Parse flags (-d, -n, -p, -s, -t, -l, -L, --shutdown, --restart, --permission-mode, --install, --update, --guide, --dry-run, -v, -h, positional DIRECTORY)
3. Validate mutual exclusion of commands; validate -p only with -n
4. Source ~/.claude-mux/config if present (user overrides apply from here on)
5. First-run detection: if config is absent and command requires it, prompt to run --install (TTY) or exit with hint (non-TTY). Commands exempt: install, update, list-templates, send, shutdown, autolaunch.
6. Apply positional BASE_DIR override if provided
7. Validate -d directory (resolve, check exists, sanitize name)
8. Validate -n directory (resolve, sanitize name)
9. If COMMAND=attach (-t): attach to named tmux session and exit
10. If COMMAND=send (-s): send command to session via tmux send-keys and exit
    - Special case: if SEND_COMMAND == "/compact", after sending, spawn a background
      subshell (disowned) with a 5s lead-in (so the pre-compact prompt clears before
      polling), then poll the pane every 0.5s up to 60s for the input prompt
      (^❯|^> ). If the prompt is detected, wait 2s for RC to settle, then send
      `Ready?` (literal, via send-keys -l) to force a fresh message that re-establishes
      the hung RC WebSocket - no session restart, no context loss. If the poll times
      out without detecting the prompt, the monitor logs and skips the ping rather
      than interrupt an in-progress compact. A has-session guard prevents pinging a
      session that was intentionally killed. The disown prevents SIGHUP from killing
      the subshell if the parent exits first. Only fires for compacts initiated via
      All compact paths — including directly-typed or RC-triggered `/compact` — are
      now covered universally via the `PreCompact` hook (`--on-compact`). The `-s`
      path no longer has a special-case monitor; the PreCompact hook handles it.
11. 45-second startup delay (skipped when stdout is a terminal or in dry-run) for LaunchAgent login use
12. Check dependencies (tmux, claude)
13. Dispatch:
    - start: discover_projects → migrate_stray_sessions → create sessions
    - launch (-d): migrate stray in target dir → create session → attach
    - new (-n): create dir (if -p) → git init → .gitignore → create session → attach
    - send (-s): tmux send-keys to named session; RC reconnect after /compact handled by PreCompact hook
    - list (-l): show active sessions (running + stopped)
    - list-all (-L): show all projects (active + idle)
    - shutdown: send /exit → poll → kill tmux sessions (all managed, or specific session(s))
    - restart: remember running sessions → for each, relaunch (or specific session(s)). Non-callers: shutdown → create. The caller (the session this runs inside) restarts in place via restart_caller_in_place (set @claude-mux-restart + /exit; the looped wrapper relaunches in-pane) — never kill-session'd
    - setmode: validate mode → for each named session, shutdown → relaunch with permission mode override
```

### Functions

#### migrate_stray_sessions()

Skipped entirely in `--dry-run` mode.

Finds interactive `claude` processes through `stray_claude_processes`: first argument `$CLAUDE_BIN`, or `node`/`claude` followed by `$CLAUDE_BIN`; a controlling terminal; no `--print` or short-flag word containing `p`; no ancestor whose command basename starts with `tmux`. Of those, it takes the ones whose working directory is in a discovered project. SIGTERMs them so the main loop can resume them via `claude -c`. Waits 2 seconds after termination only if any processes were killed.

```
migrate_stray_sessions():
    if DRY_RUN: return

    for each PID matching $CLAUDE_BIN:
        walk ancestor chain via ps -o ppid=
        if any ancestor comm starts with "tmux": skip (already in tmux)

        cwd = lsof -p PID -a -d cwd -Fn | grep ^n | cut -c2-
        if cwd is empty: skip

        if cwd == any managed_dir OR cwd starts with managed_dir + "/":
            log "Migrating stray claude session (pid=PID, cwd=cwd)"
            kill -TERM PID

    if any processes were killed: sleep 2
```

#### detect_github_ssh_accounts()

Parses `~/.ssh/config` for `Host github.com-*` entries. Sets global `GITHUB_SSH_INFO` to a prompt-ready string describing the accounts and how to use them as git remotes. Empty string if no accounts found or no ssh config.

#### ensure_git_repo(dir)

Runs `git init` if `$dir/.git` does not exist. Logged and skipped in dry-run.

#### setup_gitignore(dir)

If no `.gitignore` exists, creates one with common exclusions (secrets, credentials, Claude settings, OS, IDE, dependencies, build artifacts). Skips if file already exists. Called by `-n` (new project) only.

#### setup_default_mode(dir)

If `DEFAULT_PERMISSION_MODE` is non-empty, writes or merges `permissions.defaultMode` into `$dir/.claude/settings.local.json` using Python 3 for safe JSON merge. Logs a warning and skips on JSON parse/write failure.

#### create_claude_session(session_name, working_dir, [mode_override], [fresh_start])

Skips if a tmux session with that name already exists AND Claude is running in it. If the session exists but Claude has exited, relaunches Claude into the existing session.

Optional third argument `mode_override` overrides the permission mode for the launch command:
- `dangerously-skip-permissions` → uses `--dangerously-skip-permissions` flag
- Any other value → uses `--permission-mode <value>`
- Empty (default) → uses `--permission-mode auto`

Optional fourth argument `fresh_start` (default `false`): when `true`, omits `-c` from the Claude launch command so Claude Code starts a new conversation instead of resuming the last one. Used by `--restart --fresh`.

Refuses to launch (returns 1) while `migration_lock_active` (an AGENTS.md migration is running). Builds a system prompt via `build_system_prompt(session_name, permission_mode, working_dir)` and passes it via `--append-system-prompt-file <temp-path>` (the path, not the expanded text, so the prompt is not visible in `ps`). The permission mode is passed so Claude can include it in the ready response. The prompt has a header, rules section, and commands section.

**Header** — environment context:
```
You are running inside tmux session '<session-name>'. claude-mux path: /path/to/claude-mux
claude-mux version: <VERSION>
[Update available: <latest> (found <date>). Tell the user and suggest they say "update claude-mux" to update.]
```
The version line is always present. The update line is included only when `~/.claude-mux/.update-check` contains a version newer than the running version. The check date comes from the cache's `last_check` timestamp. Version context is built by `get_version_prompt_lines()`.

**Reference lookups** — lookup flags that Claude runs on demand rather than inlining:
```
claude-mux --guide          → conversational commands list (used for "claude-mux help")
claude-mux --commands       → full CLI reference
claude-mux --config-help    → config options with defaults, types, descriptions
claude-mux --list-templates → available project-instructions templates
claude-mux --migrate-agents-md → AGENTS.md migration report (read-only without --apply)
claude-mux --tip            → print a tip (standalone; no daily gate)
```

**Rules** — behavioral instructions:
- Can send slash commands via `-s`; never tell the user otherwise
- Always use `--no-attach` with `-d` and `-n`
- `--shutdown` and `--restart` are safe from inside a session; do NOT add `--no-attach`
- Home session is protected; `--shutdown home` requires `--force`
- **Config/template authority (role-neutral, all sessions — v2.1.0):** config and template edits (`~/.claude-mux/`) are the home session's responsibility; a session named `home` edits directly, any other session routes the change to home. One shared line, self-disambiguating; replaces the old home-only grant that falsely claimed "only home has filesystem permissions" (convention, not OS enforcement)
- Use claude-mux for ALL session management — never raw tmux/ls commands
- When user says "claude-mux help", run `claude-mux --guide` and print the output verbatim
- When user says "agent status", report session name, current model, current permission mode and context estimate; "sessions status" runs `-l`
- **Bare words are not triggers (2.7.0):** "status", "help", "tip", "ready" and "stop" alone do nothing in claude-mux; only the exact `Ready?` turn sent by claude-mux triggers the handshake reply. Rationale: the bare words collided with ordinary questions about the agent's work (`dev/features/status-trigger-split.md`)
- Trigger rules for each conversational phrase (list/start/stop/restart/restart-fresh/kill/switch/compact/clear/list templates/save-as-template/rename/move/update/hide/show/protect/unprotect/delete/tip) map to their corresponding claude-mux commands. "start session NAME" maps to `--start NAME` (resolves by name; starts if stopped, no-op if running) — *not* `-d` (which needs a path)
- **Session NAME resolution (design decision, v2.0.5):** a governing rule precedes the session-targeting triggers. Explicit "this session" / "current session" self-targets; any other named target is resolved against the appropriate list and acts only on an exact single match, otherwise asks which session - it never silently falls back to the current session. List by command type: `claude-mux -l` (running sessions) for commands that need a live session (stop, restart, restart-fresh, switch mode/model, compact, clear, get-mode); `claude-mux -L` / `-L --hidden` for project-level commands that can target idle/stopped/hidden projects (hide, show/unhide, protect, unprotect, delete). Removed the prior "or current session if none given" default from all of these. Rationale: an unresolved NAME (e.g. "the claude-mux session" said from `home`, tool-name vs session-name collision) used to restart the *current* session instead of asking.
- "update claude-mux": warn user that all sessions will restart, get confirmation, then run `--update` followed by `--restart`
- "save this as a template named NAME": `--save-template NAME` (defaults to current dir)
- "rename this project to NAME": `--rename . NAME`
- "move this project to PATH": `--move . PATH`
- "check agents migration / migrate to AGENTS.md": run `--migrate-agents-md` (no `--apply`), show the report verbatim, confirm once (files to migrate, running sessions to restart), then run `--migrate-agents-md --apply` (`--no-restart` if the user declines the restart)
- **AGENTS.md rule (conditional, `agents_md_rule`):** "This project uses AGENTS.md for project instructions. Never create or edit a CLAUDE.md or CLAUDE.local.md: any CLAUDE.md in the directory path makes Claude Code ignore every AGENTS.md, including in parent directories." Emitted only when `agents_md_supported` && `agents_md_path_clear` && `agents_md_in_walkup` hold for the project dir (3rd arg to `build_system_prompt`, else `@claude-mux-dir`, else `resolve_session_dir`), so other sessions do not pay the tokens
- "tip / tip of the day": run `--tip`, display output in the user's language

**Additional capabilities** — compressed feature list for capability discovery:
```
- Attach interactively to a session (-t — user-only, never from inside a session)
- Start a stopped session by name (--start SESSION — no-op if already running; --restart also starts a stopped session)
- Start all sessions at once (-a)
- New project with an instructions-file template (-n DIR --template NAME, -p for parent dirs; writes AGENTS.md when supported, else CLAUDE.md)
- Force-shutdown a protected session (--shutdown SESSION --force)
- Rename a project (--rename SESSION NAME) or move it (--move SESSION PATH) — migrates history and registry
- Save current AGENTS.md/CLAUDE.md as a reusable template (--save-template NAME [SESSION])
- Migrate a project tree from CLAUDE.md to AGENTS.md (--migrate-agents-md [--apply] [--no-restart]; report only unless --apply)
- Hide/show projects (--hide [SESSION] / --show [SESSION])
- Protect/unprotect sessions (--protect [SESSION] / --unprotect [SESSION])
- Move a project to trash (--delete SESSION — macOS; honors protection unless --force)
- Show all config options (--config-help)
- Run interactive setup or reconfigure (--install)
- Update claude-mux (--update)
```

If GitHub SSH accounts are found in `~/.ssh/config`, an additional line is appended listing the accounts and how to use their host aliases as git remotes.

**Injection rule checklist (standard for adding or editing an injection rule).** The injection is the primary interface, so a rule must be first-read executable by a model that has never seen claude-mux. Apply these when touching `build_system_prompt`:

1. **First-read executable.** The rule works from itself alone: no forward references, no implied knowledge of other rules.
2. **Maps, never re-teaches.** Describe how a native Claude Code or platform capability applies to claude-mux; never restate the capability's own docs (they self-document).
3. **Every example is runnable as written.** No illustrative command that would fail or mis-route if executed literally (e.g. `-s SESSION '/restart'` is a trap: there is no `/restart` slash command, restart is `claude-mux --restart`).
4. **Conflict pass.** Check the new rule against existing rules (especially the `-s`, model-resolution, and self-targeting rules) before adding; extend an existing bullet rather than shadowing it.
5. **One rule, one decision.** Each bullet answers a single which/how question; a disambiguation bullet names both sides explicitly ("use X for..., Y for...").
6. **Trigger rules vs. capability rules stay distinct.** "When user says: X" bullets prescribe action; capability bullets only inform. Never give a capability bullet trigger force (prevents spontaneous action).
7. **Minimal words for the decision carried.** Cut any sentence whose deletion would not change what the model does.
8. **House voice.** Imperative; caps only for hard imperatives (NEVER, ASK); no em-dashes in new text; commands formatted consistently with neighboring bullets.
9. **Mirror the two doc copies.** The injection is a single source (`build_system_prompt` in `src/30-helpers.sh`; both launch paths and `--print-system-prompt` consume it), so there is no second launch-function copy to sync. Still mirror the change in the README/`docs/GUIDE.md` "Session System Prompt" section (Change Checklist item), the closing gate.

**Home-only block (v2.1.0 home-prompt-split):** when `session_name == "home"`, the prompt additionally carries the home-orchestrator identity (always-on, protected, the session orchestrator: session management and project orchestration, not project work; operational posture — act without asking when intent is clear) and the home self-management triggers (show/set config, add/edit/delete templates, marker conventions). The identity ships in the injection precisely so an ancestor `CLAUDE.md` in the base directory does not have to carry it — ancestor loading would leak it into every project session underneath. Gate is the session *name* only (`home`); the recorded name-vs-directory boundary lives in `dev/features/home-prompt-split.md`. Conversely, two shared rules are made **non-home-only** via `home_desc_rule` / `config_rule` (blanked when `session_name == "home"`): the generic "the 'home' session is..." description and the "config/template edits are home's responsibility, route them there" rule. Home already carries both facts (identity + protection mechanics in the home block, config/template ownership in the self-management triggers), so injecting the shared versions into home duplicated them; and the shared config rule's old "if this session is named 'home', edit directly" clause was dead text in every non-home session. The home block's identity line now also carries the protection mechanics (`--shutdown` needs `--force`, `--restart` bypasses) that previously lived only in the shared description.

Writes the launch command to a temp script (`${TMPDIR:-/tmp}/claude-launch-XXXXXX`) and the system prompt to `<working_dir>/.claudemux-prompt` (`chmod 600`). The prompt lives in the project folder (not `$TMPDIR`) so it survives `$TMPDIR` reaping and can be regenerated across in-place relaunches; it is covered by the `.claudemux-*` gitignore pattern. The temp script uses `trap EXIT` to clean up the launch script (the wrapper owns the prompt's lifetime). Sends the temp script path to the tmux pane via `send-keys`. The prompt file is NOT deleted after the ready handshake (the wrapper re-reads and regenerates it on each in-place restart). Sleeps `SLEEP_BETWEEN` seconds after launching during `-a`.

**Restart-in-place (the looped wrapper).** The launch command runs inside a `while` loop. The system prompt is passed by file path (`--append-system-prompt-file`), so it is not visible in `ps`. The wrapper distinguishes a resume-that-failed-to-start (non-zero within ~10s → retry fresh) from a real crash. On a **clean exit (rc 0)** it checks the `@claude-mux-restart` tmux user option (set by `restart_caller_in_place`): if set, it relaunches `claude` in the *same pane* (resuming, or fresh when the option is `fresh`) rather than tearing down — consuming the option, regenerating the prompt via `claude-mux --print-system-prompt` (so the injection stays current), and backgrounding `claude-mux --await-ready` to fire the "Ready?" handshake from outside the busy pane. With no restart pending it removes the marker + prompt + launch script and tears down the tmux session. A crash (non-zero) breaks the loop, leaving the pane + marker for the auto-restore tick. This is what lets a restart's *caller* resume without an external recreate — the bug where restart-all-from-home forked home's history (killing the caller's pane SIGHUP'd the in-pane restart script before it could recreate). Paths and the `claude-mux` binary path are single-quote-escaped (apostrophe-safe); runtime vars hold the escaped values and are used double-quoted.
```bash
_marker='<working_dir>/.claudemux-running'   # single-quote-escaped
_prompt='<working_dir>/.claudemux-prompt'    # single-quote-escaped
_resume='-c'                                  # '' when fresh
while true; do
    _start=$(date +%s)
    claude ${_resume:+$_resume }--remote-control <perm_flags> --name '<session>' --append-system-prompt-file "$_prompt" 2>"$err"
    _rc=$?
    if [[ $_rc -ne 0 && $(( $(date +%s) - _start )) -lt 10 ]]; then
        claude --remote-control <perm_flags> --name '<session>' --append-system-prompt-file "$_prompt"; _rc=$?
    fi
    if [[ $_rc -eq 0 ]]; then
        _restart=$(tmux show-option -t '<session>' -qv @claude-mux-restart)
        if [[ -n "$_restart" ]]; then       # RESTART-IN-PLACE: relaunch in this pane
            tmux set-option -t '<session>' -u @claude-mux-restart   # consume (1 restart = 1 relaunch)
            _resume='-c'; [[ "$_restart" == fresh ]] && _resume=''
            claude-mux --print-system-prompt '<session>' '<mode>' > "$_prompt.new" && [[ -s "$_prompt.new" ]] \
                && { chmod 600 "$_prompt.new"; mv -f "$_prompt.new" "$_prompt"; } || rm -f "$_prompt.new"
            claude-mux --await-ready '<session>' >/dev/null 2>&1 &
            continue
        fi
        rm -f "$_marker" "$_prompt" '<launch-script>'   # clean stop: intent to stay down
        tmux kill-session -t '<session>'; break          # no lingering shell pane
    fi
    break   # crash: leave pane + marker for the tick
done
```

#### launch_home_session()

Centralizes the home-launch setup: sets `LAUNCH_DIR=$BASE_DIR`, `HOME_LAUNCH=true`, `LAUNCH_SESSION_NAME=home`, then calls `launch_single_session`. Home must go through this path (not `create_claude_session`) because the home model flag (`--model $HOME_SESSION_MODEL`) is only assembled inside `launch_single_session` under `HOME_LAUNCH`. Callers set `NO_ATTACH=true` first when they want a non-attaching start (`--start home`, `--restart home`-when-stopped, the LaunchAgent autolaunch); the interactive `-d $BASE_DIR` path leaves `NO_ATTACH` unset so it still attaches. Used by `autolaunch_dispatch` and the stopped-home branches of `--start` / `--restart`.

#### Starting sessions by name: `--start` and `--restart`-on-stopped

Both bring a session up *by name* (the restart-all path is `restart_sessions_in(list, reason)`, shared with the migration: it returns 0/1 and sets `RESTART_FAILED_SESSIONS`, and `--restart`'s own exit code ignores it) (via `resolve_session_dir`: basename scan of `PROJECT_DIRS` + `HIDDEN_PROJECT_DIRS`, special-casing `home`→`$BASE_DIR`), so neither needs a directory path. They differ only on the already-running case:

- **`--start NAME...`** (COMMAND `start-session`): "ensure it's running, don't disturb it." Stopped → start it (resume, or `--fresh` for a new conversation). Running → no-op, prints "Session 'NAME' is already running." and never cycles the live session. Multiple names handled independently; per-name errors don't abort the rest; exit non-zero if any failed. No names → error pointing to `-a` (do not silently alias start-all).
- **`--shutdown NAME... --fresh`** ("kill"): `/clear`, wait for the `--on-clear` handshake reply, then the normal shutdown, so the next `--start` resumes the empty post-clear conversation (verified live). Refuses the calling session; a failed clear falls back to a plain stop with a WARN. Design: `dev/features/shutdown-fresh.md`. Conversational triggers that discard context (kill, end this session, restart fresh, clear) ask for a yes/no in chat first (injection rule, not a CLI prompt).
- **`--restart NAME`**: "bring it up fresh." Running non-caller → kill+recreate; running caller → in-place (restart-in-place). Stopped → just start it. The stopped path was added by falling back to `resolve_session_dir` when `session_marker_dir` (live-tmux-only) returns empty, then branching on `claude_running_in_session`: running → the existing cycle; stopped `home` → `launch_home_session`; stopped non-home → `create_claude_session` (no shutdown, since nothing is running). `create_claude_session`'s own collision guard (no-op when claude is already running) is the race backstop for `--start`.

After sending the launch command, the script waits for Claude to be genuinely ready via `poll_until_ready` (shared by both launch paths). It auto-accepts the workspace trust prompt and the bypassPermissions warning (option 1 / "Yes, I accept"), then treats the session as ready only when it is not busy (the status line lacks `esc to interrupt` in its bottom lines), a prompt is drawn, and the pane is quiescent (two captures >=1.1s apart match). This avoids the old bug where the `❯` prompt is drawn during a resume-time auto-compaction (~50s) so `Ready?` misfired against the 10s timeout; the timeout is now ~120s. When ready (or on timeout) it sends `Ready?` if `pane_accepts_input` passes, and otherwise hands the handshake to `spawn_ready_handshake_monitor`, and expects Claude to respond with "Session ready!" followed by "Running [model] in [mode] mode." All managed directories are the user's own projects. `create_claude_session` runs this synchronously; `launch_single_session` runs it backgrounded so attach is not blocked.

### Gitignore template (used by -n)

```
# Secrets and credentials
.env
.env.*
!.env.example
*.pem
*.key
*.p12
*.pfx
tokens.json
credentials.json
secrets.yaml
secrets.yml

# Claude
.claude/settings.local.json

# OS
.DS_Store
Thumbs.db

# IDE
.idea/
.vscode/
*.swp
*.swo

# Dependencies
node_modules/
vendor/
__pycache__/
*.pyc
venv/
.venv/

# Build
dist/
build/
*.o
*.so
*.dylib
```

### --dry-run Flag

When `--dry-run` is passed as the first argument:

- Print every action that would be taken (git init, tmux session creation, claude command)
- Do not execute any of them
- Log to stdout instead of file
- Skip `migrate_stray_sessions()` entirely
- Exit cleanly if `BASE_DIR` doesn't exist (don't create it)
- Still creates `~/.claude-mux/config` if missing (one-time setup, not an operational action)

### Exclusion Rules

Skip any subdirectory where the directory name:

- Starts with `.` (hidden directories, includes `.claude`)
- Starts with `-` (user convention for excluded/archived folders)

Applies to each discovered project directory.

### Session Name Sanitization

At the project subdir level, the directory name is sanitized to produce a valid tmux session name:

```
session_name = dir_name
    | spaces → hyphens
    | non-alphanumeric (except hyphens) → hyphens
    | collapse consecutive hyphens
    | strip leading/trailing hyphens
```

If the result is empty (e.g. a directory named `*`), the directory is skipped with a log warning. The working directory passed to tmux is always the original (unsanitized) path.

**`--name` invariant (native cross-session-messaging dependency).** claude-mux launches every session with `--name '<session_name>'` (all four launch paths in `create_claude_session` and `launch_single_session`), so the sanitized session name is also Claude Code's native agent name -- the address that native `ListAgents`/`SendMessage` and the orchestrator project key on. This mapping is load-bearing: it makes claude-mux session names == native agent names by construction, not coincidence. If a future Claude Code changes `--name` semantics or stops honoring it, cross-session addressing and any orchestrator keying that assumes name-parity break -- this is the place to look.

### Logging

All output appended to `$LOG_DIR/claude-mux.log` (default: `~/Library/Logs/claude-mux.log`) with UTC timestamps in ISO 8601 format:
```
[2026-04-06T08:00:00Z] message
```

When stdout is a terminal (`-t 1`), output is also mirrored to stdout in real time. When run via LaunchAgent (no terminal), log file only.

In `--dry-run` mode, output goes to stdout only (not the log file).

## LaunchAgent: com.user.claude-mux.plist

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.claude-mux</string>

    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>-c</string>
        <string>exec "$HOME/bin/claude-mux" --autolaunch</string>
    </array>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <true/>

    <key>ThrottleInterval</key>
    <integer>60</integer>

    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
    </dict>

</dict>
</plist>
```

### Notes

- `RunAtLoad: true` — executes at user login.
- `KeepAlive: true` — LaunchAgent re-invokes `--autolaunch` whenever it exits. Combined with `ThrottleInterval: 60`, respawns happen at most once per minute.
- `--autolaunch` is idempotent — if the home session is already running, the respawn is a no-op.
- **KeepAlive and `--shutdown home --force`**: killing the home session directly will trigger a respawn within ~60s. To permanently stop the home session, disable the LaunchAgent: `claude-mux --install --launchagent-mode none`.
- 45-second startup delay in the script allows networking and Homebrew services to initialize.
- `~` does NOT expand in `ProgramArguments` — use `bash -c 'exec "$HOME/..."'` so bash expands `$HOME` at runtime. No hardcoded username needed.
- stdout/stderr are not redirected to files. LaunchAgent output goes to the macOS unified log. Use Console.app or `log show` for low-level LaunchAgent debugging.
- LaunchAgent runs in the user's login session, inheriting `$USER` and `$HOME`.

### AGENTS.md canonical and `--migrate-agents-md`

Design: `dev/features/agents-md-canonical.md`. Module: `src/65-agents-md-migration.sh`.

Claude Code >= 2.1.277 (`MIN_AGENTS_MD_VERSION`, a constant, gate fails closed) reads AGENTS.md when no CLAUDE.md or CLAUDE.local.md exists in cwd or any ancestor. Any CLAUDE.md / CLAUDE.local.md in the path (file, symlink or `@AGENTS.md` stub) makes it ignore every AGENTS.md; `~/.claude/CLAUDE.md` is exempt. So migration is tree-wide. claude-mux no longer creates AGENTS.md/GEMINI.md symlinks (`setup_multi_coder_files` was deleted). Gemini CLI reads AGENTS.md only if `"context": {"fileName": ["AGENTS.md"]}` is set in `~/.gemini/settings.json` (unverified whether the upstream default changed).

`claude-mux --migrate-agents-md [--apply] [--no-restart]`: read-only report by default. `--apply` migrates all of `BASE_DIR` and then restarts running managed sessions under `BASE_DIR` (`restart_sessions_in`) unless `--no-restart`. `--apply` and `--no-restart` are valid only with this command; `--dry-run` stays report-only.

**Classes.** Actions: DONE (nothing to do), MIGRATE (CLAUDE.md only: rename), LINK (AGENTS.md is a link to `CLAUDE.md`: replace with the file), IDENTICAL (both real, `cmp` equal: replace AGENTS.md), INVERSE (CLAUDE.md link to AGENTS.md: remove), STUB (CLAUDE.md is only `@AGENTS.md`: remove), GEMINI-LINK (GEMINI.md link to CLAUDE.md/AGENTS.md: delete; a real GEMINI.md is never touched). Abort classes (any one aborts `--apply` before the first change): CONFLICT, LOCAL, ANOMALY (`.claude/CLAUDE.md` or `.claude/AGENTS.md`), EXT-LINK, BROKEN-LINK, NOT-A-FILE, CASE-VARIANT (CLAUDE-family case variants only; a lowercase `agents.md` does not block), ABOVE (CLAUDE.md / CLAUDE.local.md in an ancestor of `BASE_DIR`), UNWRITABLE, LOCKED-INDEX (a git `index.lock` in a repo an operation touches), DEST-EXISTS (MIGRATE destination already present). The scan prunes `.git`, `node_modules`, `-*` and `worktrees` but not `.claude`, and matches names case-insensitively from the directory listing.

**Apply sequence:** preflight (version gate, abort classes, live lock) -> take lock -> rescan under the lock (aborts if the plan signature changed) -> write manifest -> operations top-down with per-op revalidation -> verify (no CLAUDE.md / CLAUDE.local.md in any walk-up path) -> release lock -> write marker -> restart. With nothing to do and a clean tree, `--apply` still writes the marker.

**Git handling:** `git mv -f` when CLAUDE.md is tracked; `mv -f` then `git add -- AGENTS.md` when CLAUDE.md is untracked/ignored and AGENTS.md is a tracked link; plain `mv` otherwise (`mv -n` for MIGRATE); `git rm --cached -f -q` then unlink for INVERSE/STUB/GEMINI-LINK when tracked. Never commits; never `git add -A`.

**Lock:** `BASE_DIR/.claudemux-migrating/` (`mkdir` mutex; `pid`, `started`). Read, never consumed, by `autolaunch_dispatch`, `autorestore_walk`, `create_claude_session` and `launch_home_session` via `migration_lock_active`. `launch_single_session` does not check it: it is the wrapper's in-place relaunch entry. Stale = dead or missing pid, or older than 60 minutes; launchers WARN and continue, and a later `--apply` takes a stale lock over.

**Manifest:** `~/.claude-mux/migrations/agents-md-<timestamp>.json`, written atomically before any change and rewritten after each operation (class, path, dest, repo root, method, link target, sha256, git state, status). A recovery log only: no `--undo`, no automatic rollback (decided).

**Failure path:** a failed operation or failed verify prints a "TREE IS MIXED" block (completed and pending operations, manifest path), removes the marker, releases the lock, and exits 1. Re-running is idempotent (completed paths report DONE).

**Marker and drift:** `BASE_DIR/.claudemux-agents-migrated` (date, file count, manifest) is a record, not a gate; every run rescans. `agents_md_drift_notice` (called from `on_prompt`) runs in the home session only, at most once a day (stamp `~/.claude-mux/tip-state/agents-drift`), when the marker exists, and names any CLAUDE.md / CLAUDE.local.md that reappeared (for example from `/init` or an old branch checkout).

**Templates:** `apply_template` writes AGENTS.md when `agents_md_supported` and `agents_md_path_clear` (parent path) hold, else CLAUDE.md with the reason logged. `--save-template` reads AGENTS.md, else CLAUDE.md.

## Project Markers

Per-project state lives in marker files at the project root, not in central config. This is a deliberate design choice: state follows the folder across renames, moves, and machine syncs; it's discoverable from `ls -la`; and one gitignore pattern covers all markers.

| Marker | Meaning | Created by |
|--------|---------|------------|
| `.claudemux-protected` | Session is protected at launch. `--shutdown` requires `--force`. | `claude-mux --protect` or `claude-mux --install` (for `$BASE_DIR`) |
| `.claudemux-ignore` | Project is hidden from `claude-mux -L` listings and `discover_projects()`. | `claude-mux --hide` |
| `.claudemux-name-prefix` | In a parent folder, not a project: its first line, trimmed, prefixes the session name of every project below it (nearest file wins, lookup by physical path, stops at `BASE_DIR`). `discover_projects()` skips `_`-prefixed folders directly inside it. | By hand |
| `.claudemux-running` | Auto-restore intent: this session should be alive. The LaunchAgent tick restores it if its Claude process has died. Removed on a clean in-pane `/exit` (exit 0, no restart pending) or `--shutdown`. | `write_running_marker()` at session launch (skipped for the home session) |
| `.claudemux-migrating/` | AGENTS.md migration lock (directory, at `BASE_DIR`): `pid` + `started`. Blocks launches while the owner is live and younger than 60 minutes. | `claude-mux --migrate-agents-md --apply` |
| `.claudemux-agents-migrated` | Record that `BASE_DIR` was migrated (date, file count, manifest). Not a gate; arms the daily drift notice. | `claude-mux --migrate-agents-md --apply` |
| `.claudemux-prompt` | Per-session system-prompt file passed via `--append-system-prompt-file`. In the project folder (stable, not `$TMPDIR`-reaped) so it survives and is regenerated across in-place restart relaunches. Mode 600; removed on final teardown. | `create_claude_session()` / `launch_single_session()` at launch; regenerated in-pane via `--print-system-prompt` |

**Conventions:**
- Boolean flags: empty file at `.claudemux-<name>`, presence = on.
- Richer state (future): JSON file at `.claudemux-<name>.json`.
- Always auto-gitignored via `ensure_gitignore_entry()` when created in a git-tracked project.
- Legacy `.ignore-claudemux` is still recognized by `discover_projects()` but `--hide` creates `.claudemux-ignore`.

**When NOT to use markers:**
- User-global preferences → `~/.claude-mux/config`
- Session-runtime state → tmux user options (e.g. `@claude-mux-managed`, `@claude-mux-protected`, `@claude-mux-dir`, `@claude-mux-claude-id`, `@claude-mux-restart`). `@claude-mux-restart` (`resume`/`fresh`) is the transient restart-in-place flag: set by `restart_caller_in_place`, read + consumed by the looped launch wrapper on a clean exit.
- Cross-session/runtime bookkeeping → central state under `~/.claude-mux/` (e.g. `restore-state/<session>.json` for crash-loop/stagger tracking)
- Markers are for state that should travel with the project folder.

#### Auto-restore (self-healing)

The keystone of the v2.0 self-healing milestone. A per-project `.claudemux-running` marker records "this session should be alive." The LaunchAgent re-fires `claude-mux --autolaunch` roughly every 60s (one-shot dispatch + `KeepAlive`/`ThrottleInterval=60`), so reboot recovery and a mid-day-crash watchdog are the same code path, differing only in when the tick fires.

- **Liveness:** `should_be_alive()` is the single predicate shared by the restore walk and `-l` (marker present + `AUTORESTORE` on + not crash-tripped, or a future `.claudemux-autostart` override). Death is detected with `claude_running_in_session()` (process-tree check), so a zombie (tmux pane alive, Claude dead) is restored like any other death.
- **Clean-quit vs crash:** the generated launch script removes the marker only on a clean exit (rc 0 from `/exit` or Ctrl-C ×2). A non-zero exit within ~10s of launch is treated as a resume-that-failed-to-start and retried fresh; a non-zero exit after that is a crash that leaves the marker for the tick.
- **Crash-loop guard:** `~/.claude-mux/restore-state/<session>.json` tracks `last_attempt_ts`, `death_count`, `tripped`. A death within `AUTORESTORE_MIN_HEALTHY` (300s) of the last attempt is a fast death; after `AUTORESTORE_TRIP_THRESHOLD` (3) consecutive fast deaths the session is tripped (no longer restored, shows `failed` in `-l`, a one-shot notice is routed to home). A user restart/`restart fresh`/setmode/`-d` clears the state via `restore_state_clear()`.
- **Staggering:** the tick launches at most `STAGGER_CONCURRENCY` sessions per `STARTING_WINDOW`, counting recent attempts via `last_attempt_ts`, in deterministic (sorted) order, home first and outside the batch.
- **`-l` statuses:** a non-running marked session shows `queued` (tick will restore), `failed` (tripped), or `stopped` (`AUTORESTORE` off / no marker), all derived through the same state so the listing never promises a restore the tick won't perform.

#### Claude Code upgrade detection

A running session keeps the `claude` process spawned from whatever binary was on PATH at launch, so an out-of-band upgrade (`brew upgrade`, npm, curl) does not take effect until the session restarts. Detection is **decoupled from the `--autolaunch` tick**: a stale-binary session is by definition running, so the v1.15.0 `UserPromptSubmit` hook already fires in it.

- **Identity:** `claude_binary_id()` = `realpath(claude):mtime`. A cask upgrade repoints the versioned symlink (realpath changes); an npm/curl in-place upgrade bumps mtime. One signal covers both, with no macOS process introspection.
- **Capture:** stored at launch in the `@claude-mux-claude-id` tmux option (set in both launch paths, including the already-running backfill branches). A `--restart` re-captures it to the current binary, so a real restart self-clears the staleness; a tmux option (not the conversation-keyed JSON state) is used precisely because the conversation UUID persists across restarts.
- **Detect + notify:** `detect_claude_upgrade()` runs in `on_prompt` after the `is_handshake` no-op (v2.0.8) but before the tip/update cheap-guard (always-on, except on a `Ready?` handshake turn, which exits first). It resolves the session via tmux, compares the stored id to the current one, and on change injects a one-shot notice ("Claude Code was upgraded since this session started; say 'restart this session'") then acknowledges by overwriting the option (so it does not repeat until the next upgrade). Silent no-op if not in tmux or the option is unset. Notify-only: never auto-restarts, never auto-upgrades.

### ensure_gitignore_entry(dir)

If `$dir/.git` exists, appends `.claudemux-*` to `$dir/.gitignore` (idempotent — checks for existing entry before appending). Called automatically when `--hide` or `--protect` creates a marker.

### encode_claude_path(path)

Encodes an absolute path to the format Claude Code uses for `~/.claude/projects/` folder names: every non-alphanumeric character (slashes, hyphens, dots, spaces) is replaced with `-`. Uses `printf '%s'` (not `echo`) to avoid trailing newlines becoming an extra `-`. Verified empirically against real `~/.claude/projects/` entries.

### tip_of_day()

Prints one tip from the embedded ~39-tip array, unconditionally. No gating: `--tip` always works regardless of `TIP_OF_DAY`, and `on_prompt` applies its own gate (home-only, once/day global as of v2.0.15). (Prior to v1.15.0 this function carried a `--session` daily-gate mode and a `TIP_OF_DAY` early-return; both were removed.)

Tip selection: `daily` mode → `(day_of_year - 1) % num_tips`; `random` mode → `RANDOM % num_tips`.

### Tip and update delivery: the UserPromptSubmit hook

**Why this design.** The pre-v1.15.0 tip delivery used a `Stop` hook. Stop-hook stdout is routed to the transcript, not the conversation, so it never appeared (in the terminal or in Remote Control). A global daily gate (`~/.claude-mux/.tip-date`) made it worse: the invisible Stop path claimed the gate before the visible session-start `send-keys` path could run, starving it. Separately, the update notice never reached running sessions: `check_for_update` is TTY-gated (never runs under Claude's Bash tool) and the in-session notice was built only at launch.

v1.15.0 replaces both with a single Claude Code `UserPromptSubmit` hook calling `claude-mux --on-prompt`. UserPromptSubmit stdout **is** injected into the conversation context (proven to surface in Remote Control), making it the correct delivery path for both notices.

**`on_prompt()` flow:** (as of v2.0.8 the stdin parse runs first so the handshake check can precede everything; the tip gate went home-only + global-stamp in v2.0.15)
1. Read the hook's stdin JSON (via `python3`) for the `is_handshake` flag only (`prompt.strip() == "Ready?"`). `session_id` is no longer read: the tip is gated home-only + a global stamp (below), and the two actionable notices are persist-while-relevant and keep no per-session state (v2.0.10).
2. **Handshake no-op (v2.0.8):** if `is_handshake`, `exit 0` immediately — inject nothing. The `Ready?` handshake is a synthetic prompt claude-mux sends itself after a restart / compact-reconnect; the session's two-line ready reply swallows any injected text, so a tip / update / upgrade notice here is lost **and** (for the tip) would burn its once-per-day budget. The no-op precedes `detect_claude_upgrade`, so the upgrade notice is also deferred to the first real prompt.
3. `detect_claude_upgrade` (always-on; needs no `session_id`). Then the cheap guard: if both `TIP_OF_DAY` and `UPDATE_CHECK` are false, flush any upgrade notice and `exit 0`.
4. **Tip (home-only, once/day global — v2.0.15):** if `TIP_OF_DAY`, read the tmux session name (`display-message -p '#S'`); only if it is `home` read the **single global** stamp `~/.claude-mux/tip-state/tip.json` (`{tip_date}`). If `tip_date != today`, emit the tip, write today's date to `tip.json`, and one-time-sweep any orphaned legacy `<uuid>.json` stamps (excluding `tip.json`). Non-home sessions never show the tip. This replaced the per-session `<session_id>.json` gate, whose UUID rotated on every `/clear`/restart and re-showed the tip.
5. **Update notice (persist-while-relevant — v2.0.10):** if `UPDATE_CHECK`, read the cache (`~/.claude-mux/.update-check`); if `latest > VERSION`, emit the update notice every prompt (no per-session throttle to burn — the condition self-clears when the user updates and `VERSION` rises past `latest`). Claude de-dups within a conversation via the once-per-session instruction in the standing notice rule (`build_system_prompt`).
6. **Background refresh:** if the cache is stale (>24h since `last_check`), spawn a disowned `claude-mux --update-check-bg`. The in-flight lock is a **directory** (`~/.claude-mux/.update-checking`): `mkdir` is atomic on POSIX, so only the process that creates it spawns the check and concurrent prompts that lose the race skip. A lock older than 5 minutes is treated as orphaned (`rmdir`, then re-acquire). The hook never blocks on the network.
7. Prepend the always-on upgrade notice; print accumulated notices (may be empty).

The injected text *instructs* Claude to surface it (the notice is seen, not force-displayed) — the one tradeoff of this delivery path, accepted because it is the only one that reaches RC.

**`update_check_bg()`** performs the GitHub `releases/latest` curl (max 5s), refreshes `~/.claude-mux/.update-check` (`<now> <latest> <last_notify>`, resetting `last_notify` to 0 if the version changed), and always clears the `.update-checking` lock. It produces no output and always exits 0.

**Hook format in `.claude/settings.local.json`:**
```json
{
  "hooks": {
    "PreCompact": [{
      "hooks": [{"type": "command", "command": "/path/to/claude-mux --on-compact", "timeout": 10}]
    }],
    "SessionStart": [{
      "matcher": "clear",
      "hooks": [{"type": "command", "command": "/path/to/claude-mux --on-clear", "timeout": 10}]
    }],
    "UserPromptSubmit": [{
      "hooks": [{"type": "command", "command": "/path/to/claude-mux --on-prompt", "timeout": 5}]
    }]
  }
}
```

The `SessionStart` hook (matcher `clear`) fires the ready handshake after `/clear`, at parity with the `PreCompact` hook for `/compact`. `SessionStart` also fires on `startup`/`resume`/`compact`; the `--on-clear` handler reads the hook's stdin `source` and no-ops unless it is `clear`, so it never double-fires against the launch-path handshake. The `PreCompact` and `SessionStart` `--on-clear` hooks are always-on; `--on-prompt` is registered only when the daily tip or update check is enabled.

The hooks live in `.claude/settings.local.json` (highest precedence, safe from array-replace merge behavior in Claude Code's settings hierarchy).

**`on_compact()` lifecycle:** Managed by `setup_claude_mux_permissions()`. Always registered (not gated on `TIP_OF_DAY` or `UPDATE_CHECK`). Removed by `--uninstall`. Fires for every `/compact` regardless of trigger (manual, auto-compact, or via `-s`); spawns a disowned monitor that polls the pane for prompt return (up to 120s) then sends `Ready?` to reconnect RC.

**`on_prompt()` lifecycle:** Managed by `setup_claude_mux_permissions()`. Registered when **either** `TIP_OF_DAY` or `UPDATE_CHECK` is enabled (it serves both), and removed only when both are off. The same function removes any legacy `Stop --tipotd` hook from pre-upgrade projects.

- **Added by:** `--install`; `-d`/session launch (`create_claude_session()`); `-n`/new project; `--restart`; `launch_single_session()` (home/LaunchAgent); `--enable-tips` (walks all projects).
- **Removed by:** `--delete` (project removed); `--disable-tips` *only if* `UPDATE_CHECK` is also off; `--uninstall` (full teardown).
- **No hook action:** `--shutdown`; `--hide`/`--show`; `--protect`/`--unprotect`; `--rename`/`--move` (`settings.local.json` travels with the folder).

**Legacy `--tipotd`:** retired as a silent no-op (early `exit 0` before config load). Pre-upgrade sessions may still call it on stop until they restart; `setup_claude_mux_permissions()` strips the stale Stop hook at the next launch.

### enable_tips() / disable_tips()

`enable_tips()`: sets `TIP_OF_DAY=true` in config, discovers all projects (including hidden), and calls `setup_claude_mux_permissions()` on each (registers the on-prompt hook).

`disable_tips()`: sets `TIP_OF_DAY=false` in config, discovers all projects, and calls `setup_claude_mux_permissions()` on each. The on-prompt hook is removed only if `UPDATE_CHECK` is also false; otherwise it stays to deliver update notices (the disable message reflects this).

Both use `set_tip_config()` helper to update the config file and `update_all_project_hooks()` to walk all project dirs.

### do_update(): applying `--update`

`claude-mux --update` (conversational: "update claude-mux") fetches the latest GitHub release tag, then:

- if already current or newer, reports and exits without changes;
- if installed via Homebrew, delegates to `brew upgrade claude-mux`;
- otherwise downloads the release asset and validates it before replacing the on-disk script: it must start with a `#!` shebang, be at least 1000 bytes, and contain a matching `VERSION="<latest>"` line. A failed validation aborts without overwriting.

Because claude-mux is a script read fresh from disk on each call, the new version takes effect on the next invocation; running sessions keep their baked-in injection until restarted, so `--update` runs `--restart` afterward (the conversational trigger warns first). The terminal update notice (printed by `check_for_update` on interactive runs, stderr, throttled to once per 7 days per version via the cache's `last_notify`) points the user here.

### do_uninstall()

Removes all claude-mux traces from Claude Code settings:
1. Walks all known project dirs (base + discovered + hidden), removes from each `.claude/settings.local.json` only what claude-mux added: hook objects whose command is a `claude-mux` path plus `--on-prompt`, `--on-compact`, `--on-clear` or `--tipotd` (one by one, then empty entries); the rules `Bash(X)` and `Bash(X *)` for `X` = `claude-mux`, `*/claude-mux`, or an absolute `claude-mux` path; the home `Read`/`Edit`/`Write(~/.claude-mux/**)` rules and directory entry. Keeps `defaultMode` and all other items. Writes `{}` if nothing is left; never deletes the file.
2. Unloads and removes the LaunchAgent plist.
3. If interactive, prompts to remove `~/.claude-mux/` (config, templates, logs). Non-interactive: keeps it.
4. Reports the binary path for manual removal.

### save_template_command(name, [dir])

Copies `AGENTS.md` (else `CLAUDE.md`) from `dir` (default: current directory) to `~/.claude-mux/templates/<safe_name>.md`. Name transformation: lowercase + `tr -c '[:alnum:]' '-'`. Path traversal guard: verifies resolved template path stays inside `TEMPLATES_DIR`. Refuses if neither file is present; refuses overwrite unless `--force`. Supports `--dry-run`.

### rename_move_command(src, dst, mode)

Renames or moves a project directory with full registry migration.

- `mode=rename`: `dst` is a plain name (no slashes); renames within same parent.
- `mode=move`: `dst` is a parent directory; project moves there keeping its name.

Steps:
1. Resolve and validate `src` (must exist, must not be `$BASE_DIR`)
2. Compute destination path; refuse if destination already exists
3. If project is protected, require `--force`
4. Stop running session (if any) before moving
5. `mv src dst`
6. Rename `~/.claude/projects/<encode_claude_path(src)>` → `~/.claude/projects/<encode_claude_path(dst)>` (logs warning on failure, non-fatal)
7. Update `root` field in `~/.claude/homunculus/projects.json` and per-project `project.json` files via `python3` (no `jq` dependency)
8. Restart session in new location if it was running (spawns `claude-mux -d dst --no-attach`)

Supports `--dry-run` (shows all planned steps without executing). Supports `--force` (overrides protection).

### is_claude_mux_session(session_name)

Returns true if the tmux session has the user option `@claude-mux-managed = 1`. This option is set at every session-creation site (`create_claude_session`, `launch_single_session`). Used for collision detection: if a session name is taken by a non-managed session, claude-mux refuses to overwrite it and logs a warning.

### move_to_trash(path)

macOS-only. Moves `$path` to `~/.Trash/`. On name collision, appends a timestamp suffix (`-YYYYMMDD-HHMMSS`). Refuses if the path is outside `$HOME` (different filesystem, `mv` would not be atomic). Called by `delete_command()`.

### delete_command(arg, force, yes)

Pre-flight checks:
1. Path must be under `$HOME` (refuse with clear error otherwise)
2. Path must not be `$HOME`, `$BASE_DIR`, or an ancestor of `$BASE_DIR`, compared as physical paths with a trailing `/`
3. Platform must be macOS (Darwin)
4. If `.claudemux-protected` exists, require `--force` to proceed

Then:
- If a claude-mux session exists for the project, shuts it down (with `FORCE=true`)
- Confirms via TTY prompt unless `--yes` / `-y` is set (or the chat confirmation exchange replaces the TTY prompt)
- Calls `move_to_trash()` on the logical path, so a project reached through a symlink moves the link

## Edge Cases

| Case | Handling |
|------|----------|
| No prior Claude session in directory | `claude -c` fails, `\|\|` falls back to `claude --remote-control --name <name>` |
| Directory has no `.git` | Script runs `git init` before launching Claude |
| tmux session already exists with claude running | Skip, log, continue to next |
| Claude exited but tmux session still alive | Detect via process tree check; relaunch claude into existing session |
| No Claude projects found | Log warning, exit cleanly |
| BASE_DIR does not exist | Created automatically (dry-run: exit cleanly with warning) |
| Folder name starts with `-` | Excluded from discovery |
| Folder name starts with `.` | Excluded from discovery (hidden directories pruned) |
| `.claudemux-ignore` present (or legacy `.ignore-claudemux`) | Project excluded from discovery |
| Folder name contains spaces or special chars | Session name sanitized (spaces→hyphens, specials stripped); original path used as working dir |
| Folder name sanitizes to empty string (e.g. `*`) | Logged as warning, skipped |
| Script re-run after adding new project | Creates session for new folder, skips existing sessions |
| tmux or claude not installed | Dependency check at startup exits with error |
| Stray claude process outside tmux in managed dir | SIGTERMed; new tmux session resumes via `claude -c` |
| Stray claude process in unmanaged dir | Left untouched |
| Claude Desktop or IDE extension processes | Not matched — filter uses full path `/opt/homebrew/bin/claude` |
| `~/.claude-mux/config` does not exist | Created with commented defaults on first run |
| `.claude` exists as a file (not dir) | `mkdir -p` fails; `setup_default_mode` logs warning and skips |
| `settings.local.json` contains invalid JSON | Python merge fails; logs warning and skips |
| No GitHub SSH accounts in `~/.ssh/config` | `GITHUB_SSH_INFO` is empty; prompt omits the SSH section |
| Multiple GitHub SSH accounts | All injected into system prompt with their host aliases |

## Testing Instructions

### Phase 1: Dry Run

```bash
chmod +x ~/bin/claude-mux
claude-mux --dry-run
```

Verify output lists correct directories, session names, git init targets, and detected GitHub SSH accounts. Confirm no files are created or modified.

### Phase 2: Single Session

Test with one project directory:

- Verify tmux session is created with correct name
- Verify Claude starts with Remote Control enabled
- Verify `~/.claude-mux/config` was created on first run
- Verify re-running the script skips the existing session

### Phase 3: Full Run

```bash
claude-mux
claude-mux -L
```

Verify all expected sessions are running. Connect via `claude-mux -t <name>` and confirm Claude is running with the correct system prompt (check session name, claude-mux commands, and GitHub SSH accounts).

### Phase 4: Session Migration

With a Claude process running outside tmux in a managed directory, run the script and verify:
- The stray process is terminated
- A new tmux session is created for that directory
- `claude -c` resumes the conversation

### Phase 5: LaunchAgent

```bash
# Install (preferred)
./install.sh

# Or manually:
cp com.user.claude-mux.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.user.claude-mux.plist

# Verify
launchctl list | grep claude-mux

# Check logs
tail -f ~/Library/Logs/claude-mux.log

# Unload for debugging
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.user.claude-mux.plist
```

### Phase 6: Reboot Test

Restart the Mac. After login, wait 60 seconds, then verify:

```bash
claude-mux -L
```

All sessions should be running. Check `~/Library/Logs/claude-mux.log` for any errors.

## Translation Standards

When creating or updating translated READMEs in `translations/`, follow these rules for consistency.

**Keep in English (load-bearing or universal):**
- CLI flags and commands (`--guide`, `-l`, `--shutdown`, etc.)
- Product/proper names (Claude Code, claude-mux, tmux, Remote Control, LaunchAgent, Homebrew, GitHub)
- Real file paths and config keys (`~/.claude-mux/`, `BASE_DIR`, `DEFAULT_PERMISSION_MODE`, etc.)
- Environment variable names
- The "Session System Prompt" code block -- literal injected prompt text, not prose
- Status keywords in tables (`running`, `protected`, `stopped`, `idle`) -- literal program output strings

**Translate to target language:**
- Section headers and body prose
- Conversational example labels (`You:` / `Claude:`) to native equivalents (`Tu:`, `あなた:`, `Du:`, etc.)
- Conversational dialogue prose
- Descriptive text in tables (around the status keywords)
- Inline shell comments in code blocks (the `# ...` text after a command) -- these are explanatory prose, not code. Example: `claude-mux -l   # list active sessions` to `claude-mux -l   # liste les sessions actives` (French)

**Placeholder translation in code examples -- script-aware:**
- **Latin-script languages** (`es`, `fr`, `de`, `pt-BR`, `it`): translate generic placeholders like `~/path/to/your/project` to local equivalents (`~/ruta/a/tu/proyecto`, `~/chemin/vers/votre/projet`, `~/pfad/zu/deinem/projekt`)
- **Non-Latin languages** (`ja`, `ko`, `zh-CN`, `he`, `ar`, `hi`, `ru`): keep ASCII placeholders -- mixing native script with ASCII paths in code blocks reads awkwardly. Use clearer English names if helpful (e.g., `~/projects/my-app`)
- **Identifier-style example names** (`my-app`, `api-server`, `data-pipeline`): keep ASCII regardless of target language -- they are example identifiers, not prose

**Tone and style:**
- Match English tone: developer-direct, concise
- No em dashes, no marketing fluff
- No LLM-stereotype phrases: "leverage", "delve", "streamline", etc.
- Use the formal/technical register appropriate to the target language

## Deprecation Policy

When changing or removing existing behavior:

1. **Deprecate first**: print a warning when the old behavior is invoked. Keep it functional. Document under "Deprecated" in `CHANGELOG.md`.
2. **Wait at least one minor version** (preferably two) before removing.
3. **Removal**: drop the code, document under "Removed" in `CHANGELOG.md`. Keep a brief migration note.

Example: `LAUNCHAGENT_MODE=batch` was deprecated in v1.4 and removed in v1.5. The legacy `LAUNCHAGENT_ENABLED=true` still works but maps to `home`.

**Waiver (2.4.0):** `MULTI_CODER_FILES` and `--no-multi-coder` skip the "keep it functional" step. They are accepted no-ops with a once-only warning from the first release, because the symlinks they controlled are exactly what the AGENTS.md change removes. Consequence, accepted: Codex users in unmigrated trees no longer get an auto-created AGENTS.md link. Both are deleted in a later minor (with `config_help`, `commands_help`, `config.example`, README, GUIDE and CLI docs).

Don't remove features without warning users first. Don't break someone's working setup without an upgrade path.

## Resolved Implementation Notes

1. **Plist path expansion**: `~` does not expand in `ProgramArguments` — resolved by using `bash -c 'exec "$HOME/..."'` so bash expands `$HOME` at runtime. No hardcoded username in the repo.
2. **`claude -c` exit code**: Confirmed non-zero on no prior session; `||` fallback works correctly.
3. **tmux send-keys quoting**: Resolved by writing a temp script and sending its path, avoiding shell quoting complexity in `send-keys`.
4. **Rate limiting**: 5-second sleep between launches mitigates simultaneous RC registration issues.
