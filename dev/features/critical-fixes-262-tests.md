# Test plan: critical-fixes-262

This doc holds the test cases, their results, and the review findings. The design is in `critical-fixes-262.md`.

## Setup

1. Create a scratch `HOME` in the session temp folder; do not name it `home`. Pass it and every project as a `/private/...` path.
2. Write a scratch config: `BASE_DIR` under that `HOME`, `TMUX_BIN`, `CLAUDE_BIN`, `UPDATE_CHECK=false`, `TIP_OF_DAY=false`, `LAUNCHAGENT_MODE=none`.
3. Make `TMUX_BIN` a wrapper that runs `tmux -L cm262 -f /dev/null` and unsets only `TMUX_TMPDIR`.
4. Make `CLAUDE_BIN` a stub that re-execs itself with `exec -a claude`, so its process name is `claude` and its first argument is still `$CLAUDE_BIN`.
   - It answers `--version` without reading input.
   - It draws an input row, logs each typed line, exits on `/exit`, changes directory on a typed `/cd DIR`, and logs SIGTERM.
5. Run the repository build by absolute path with `env -i`, the scratch `HOME`, `TMPDIR` in scratch, and a `PATH` without `/opt/homebrew/bin` or `~/bin`.
6. Never create `$HOME/Library/LaunchAgents/com.user.claude-mux.plist` in the scratch `HOME`.
7. Before each destructive case, assert that `$TMUX_BIN start-server \; display-message -p '#{socket_path}'` ends in `cm262`.
8. Run every command under a timeout. After each launch, wait for the stub's `Ready?` log line before acting.
9. Reset the fixture for each case: `kill-server`, then stop leftover claude-mux processes by PID.
10. Start `api` before `api-server` in fixtures that need both running.

## Cases

In every case with `api-server`, also check that its `@claude-mux-dir`, its `@claude-mux-protected`, its folder, and its stub log are unchanged.

| ID | Case | Expected |
|----|------|----------|
| T1 | `api` stopped, `api-server` running, one command per fixture: `--shutdown api`, `--restart api`, `--start api`, `-s api '/x'`, `--permission-mode plan api`, `--get-mode api`, `--protect api`, `--unprotect api`, `--hide api`, `--show api`, `--rename api z`, `--move api DEST`, `--save-template t api`, `--delete api --yes` | Each acts on `api` or reports it; `api-server` unchanged |
| T2 | Both running: `--shutdown api`, then a fresh fixture with `--delete api --yes` | Only `api` stops; `api-server` keeps running |
| T3 | `api` running unprotected, `api-server` running protected; bare `--shutdown` | `api` stops; `api-server` keeps running |
| T4 | Exact running name | Resolves and acts as before |
| T5 | Unmanaged tmux session `notes` with its cwd in another folder; stopped project `notes` | Resolves to the project folder |
| T6 | Managed session; `-s NAME '/cd OTHER'` moves its pane | Resolves to `@claude-mux-dir` |
| T7 | Two folders with one session name, one hidden: `--delete`, `--hide`, `--protect`, `--start`, `--restart` | "is ambiguous" with both paths; exit 1; nothing changes |
| T8 | `--delete` of a project at `$HOME`; at `BASE_DIR`; at an ancestor of `BASE_DIR` (`-d $H/a` with `BASE_DIR=$H/a/base`); at `BASE_DIR` through a symlink (managed session with `@claude-mux-dir` set to the link) | Refused |
| T8a | `--delete` of `$H/a/ba` with `BASE_DIR=$H/a/base` | Allowed |
| T8b | `--delete` of a project reached through a symlink | The link moves to the trash; the target stays |
| T9 | `NAME --shutdown`, `NAME --shutdown --fresh`, `NAME --restart`, `NAME --start` | Error naming the flag; exit 1; no session touched |
| T10 | `claude-mux DIR` and `claude-mux -d DIR --no-attach` | Launch as before |
| L1 | `api-server` running; `-d .../api --no-attach` | New `api` session |
| L2 | `api-server` running, `api` stopped; `-a` | `api` created |
| L3 | `api` has `.claudemux-running` and is not running, `api-server` running; `--autolaunch` | `api` relaunched |
| L4 | `home` stopped, `homelab` running; `notify_home` fires | Nothing typed into `homelab` |
| L5 | Only `api-server` running; `-t api </dev/null` | "No tmux session named 'api'"; exit 1 |

Stray-claude cases (T11 to T13) share one fixture. Each process is long-lived, holds stdin open through a fifo, and has its cwd at the physical `DIR`.

| ID | Case | Expected |
|----|------|----------|
| T11 | `-d DIR --dry-run`, with a full-path stub outside tmux in `DIR` | Nothing killed |
| T12 | `-d DIR`: a fake `${CLAUDE_BIN}-mux --on-prompt`; a stub inside a cm262 session with another name; `$CLAUDE_BIN -p` outside tmux; `less $CLAUDE_BIN` | None killed |
| T13 | Same run: a full-path interactive stub outside tmux in `DIR` (positive control) | Sent SIGTERM; session launched in tmux |
| T14 | Project with `.git`; `.gitignore` without a final newline, with one, and empty; trigger with `--hide` | Pattern on its own line; earlier lines unchanged |
| T15 | `--uninstall` on a file with: rules for the current path, an older path, `claude-mux`, and `*/claude-mux`; home rules and directory; hooks; the user's own `Read(.../claude-mux/**)`, `additionalDirectories` entry `.../development/claude-mux`, and hook `/x/my-hook --on-prompt`; one entry holding a claude-mux hook and a user hook | Only claude-mux items removed; the mixed entry keeps the user hook; `defaultMode` kept |
| T16 | `--uninstall` on a hand-made file with only claude-mux items | File holds `{}` |
| S1 | `make check` with one bare `-t "$x"` added to a scratch copy | Fails |
| T17 | `make check`, `make lint`, `make smoke` | Pass |

## Live check after deploy

On the real server, with throwaway projects `zz-api` and `zz-api-server`:
1. Start both. Stop `zz-api`, then run `--shutdown zz-api` and `--delete zz-api --yes`.
2. Confirm that `zz-api-server` still runs. Then delete both.

## Review findings

Test-plan review, 2026-11-28 (Opus, high effort). No Critical findings.

| ID | Finding | Outcome and reason |
|----|---------|--------------------|
| P1 | A bash stub never counts as Claude running, so T2 and T3 cannot fail | Fixed: stub re-execs as `claude` |
| P2 | T3 needs an unprotected `api` beside a protected `api-server` | Fixed: T3 setup |
| P3 | T11 to T13 can pass for the wrong reason | Fixed: fixture rules, positive control |
| P4 | Launch paths untested; `-d api` rewrites `api-server`'s folder (probe) | Fixed: L1 to L3 and the unchanged-state check; part 1 covers the code |
| P5 | Rare tmux sites untested | Fixed: static check S1 (AGENTS.md cheap-check rule), L3 to L5, `notify_home` literal |
| P6 | Uninstall misses `Bash(*/claude-mux)` from older versions | Fixed: design part 7, T15 |
| P7 | Uninstall removes whole hook entries | Fixed: per-hook removal, T15 |
| P8 | T16 cannot reach `{}` because of `defaultMode` | Fixed: hand-made file; `defaultMode` kept (decision) |
| P9 | Symlink handling in delete | Fixed: compare physical with `/`, move logical; T8a, T8b |
| P10 | `--start` and `--restart` hide "is ambiguous" | Fixed: stderr passes through; T7 |
| P11a | A candidate whose folder is gone | Fixed: resolver skips it |
| P11b | Session name differs from its folder's name | Dropped: no requirement; not Critical |
| P12 | Wrapper should unset only `TMUX_TMPDIR`; `TMPDIR` lost under `env -i` | Fixed: setup |
| P13 | Background pollers outlive the timeout | Fixed: wait for `Ready?`, reset between cases |
| P14 | Fixture hazards (`home` folder, case interaction, T5, T6, T8, T14) | Fixed: setup and cases |
| P15 | npm assumption unverified; any-word match hits other programs | Fixed: assumption recorded; first or second argument only |
| P16 | Minor: `display-message` wording, flag name, CHANGELOG note | Fixed: design |
| Q4 | `-p` skip and ancestor refusal not needed by findings | Kept: both trace to CR2 and F3 |
