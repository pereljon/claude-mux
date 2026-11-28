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
| T12 | `-d DIR`: a fake `${CLAUDE_BIN}-mux --on-prompt`; a stub inside a cm262 session with another name; `$CLAUDE_BIN -p` outside tmux; `less $CLAUDE_BIN`; a headless stub without `-p` and without a terminal; `$CLAUDE_BIN -pc` with a terminal | None signalled |
| T13 | Same run: a full-path interactive stub outside tmux in `DIR`, with a controlling terminal (positive control) | Sent SIGTERM; session launched in tmux |
| T14 | Project with `.git`; `.gitignore` without a final newline, with one, and empty; trigger with `--hide` | Pattern on its own line; earlier lines unchanged |
| T15 | `--uninstall` on a file with: rules for the current path, an older path, `claude-mux`, and `*/claude-mux`; home rules and directory; hooks; the user's own `Read(.../claude-mux/**)`, `additionalDirectories` entry `.../development/claude-mux`, and hook `/x/my-hook --on-prompt`; one entry holding a claude-mux hook and a user hook | Only claude-mux items removed; the mixed entry keeps the user hook; `defaultMode` kept |
| T16 | `--uninstall` on a hand-made file with only claude-mux items | File holds `{}` |
| S1 | `make check` with one bare `-t "$x"` added to a scratch copy | Fails |
| T17 | `make check`, `make lint`, `make smoke` | Pass |

## Live check after deploy

On the real server, with throwaway projects `zz-api` and `zz-api-server`:
1. Start both. Stop `zz-api`, then run `--shutdown zz-api` and `--delete zz-api --yes`.
2. Confirm that `zz-api-server` still runs. Then delete both.

## Results

Run 2026-11-28 on the uncommitted working tree (base `2ec5146`), tmux 3.8 on `-L cm262`, bash 3.2. "Before" is the unmodified build. Fixture notes: L3 and L4 set `LAUNCHAGENT_MODE=home`, because `--autolaunch` does nothing under `none`. L4 makes the home stub exit at once, so home is stopped when `notify_home` fires. T10 runs the positional form as `DIR --no-attach`, because a bare `DIR` attaches. T6 makes the stub the pane's foreground process group so `pane_current_path` follows its `cd`. The harness runs under a tmux server, so the T11 to T13 strays are orphaned to launchd. T12 runs `less $CLAUDE_BIN` as `exec -a less cat $CLAUDE_BIN -` so that it stays alive on a fifo.

| ID | Before | After | Note |
|----|--------|-------|------|
| T1 | fail | pass | Before: 13 of 14 commands acted on or reported `api-server` (stopped, protected, hidden, renamed, moved, deleted, typed into, template copied); only `--shutdown api` was already exact |
| T2 | fail | pass | Before: both `--shutdown api` and `--delete api` also killed `api-server` |
| T3 | fail | pass | Before: protected `api-server` killed by bare `--shutdown` |
| T4 | pass | pass | Exact running name: protect, `-s`, shutdown |
| T5 | fail | pass | Before: protected the unmanaged session's cwd |
| T6 | fail | pass | Before: hid the folder the pane had moved to |
| T7 | fail | pass | "is ambiguous" with both paths, exit 1, nothing changed, for all five commands |
| T8 | fail | pass | `$HOME` and `BASE_DIR` were refused before; the ancestor and the symlinked `BASE_DIR` were not |
| T8a | pass | pass | `a/ba` beside `a/base` deleted |
| T8b | fail | pass | Before: the target folder went to the trash; now the link does |
| T9 | fail | pass | Before: `api --shutdown` stopped every session, `api --restart` restarted all |
| T10 | pass | pass | Positional and `-d` launches unchanged |
| L1 | fail | pass | Before: `api` not created; `api-server`'s `@claude-mux-dir` rewritten to `api` |
| L2 | fail | pass | Before: `-a` skipped `api` and rewrote `api-server` |
| L3 | fail | pass | Before: `api` not relaunched |
| L4 | fail | pass | Before: the notice was typed into `homelab` and its dir rewritten |
| L5 | fail | pass | "No tmux session named 'api'", exit 1 |
| T11 | fail | pass | Before: `--dry-run` killed all five strays |
| T12 | fail | pass | All six survive; checked by the stubs' SIGTERM logs. Run 1 killed `less $CLAUDE_BIN` (design wording, fixed); the headless and `-pc` sub-cases were added after the pre-merge review |
| T13 | pass | pass | Interactive stray got SIGTERM; session launched in tmux |
| T14 | fail | pass | Before: `build/.claudemux-*` merged line |
| T15 | fail | pass | Before: the user's `Read(.../claude-mux/**)`, directory entry, and mixed hook entry were removed |
| T16 | fail | pass | Before: the file was deleted; now it holds `{}` |
| S1 | n/a | pass | A bare `-t "$x"` in a scratch clone fails `make check` at `check-tmux-targets` |
| T17 | n/a | pass | `make check` passes in a scratch clone with the changes committed. In the repo: `make build`, `make codemap`, `make lint` (no new shellcheck findings), `make smoke`, and the static check pass |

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

Pre-merge code review, 2026-11-28 (Opus, high effort), on `964c7d9`. Verdict: ready after finding 2, the docs, and a decision on finding 1.

| ID | Finding | Outcome and reason |
|----|---------|--------------------|
| M1 | A headless run without `-p` (`-pc`, or stdout not a terminal) can still be selected as a stray | Fixed: trigger verified in `claude --help`; breaks CR2. A stray needs a controlling terminal; clusters with `p` count as `-p`. T12 extended, T13 given a terminal |
| M2 | The test record still showed T12 failing, and its case row was overwritten | Fixed: AGENTS.md rule on reporting checked results |
| M3 | Resolving a running session's name now scans all projects (0.1 s to 3.7 s on 82 projects) | Dropped: no requirement; not Critical |
| M4 | The target checker misses continued lines, flag clusters, and tmux called another way | Fixed in the design text: scope stated; none of these forms are in `src/` |
| M5 | Ancestor test misses a project at `/`; `--start` prints two errors; stale comment in `--restart` | Comment fixed (it describes changed code); the rest dropped: no trigger or requirement |
