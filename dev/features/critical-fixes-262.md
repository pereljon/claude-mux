---
kind: feature
lifecycle: shipped
feature: critical-fixes-262
status: SHIPPED in v2.6.2 on 2026-11-28; live-checked on the real tmux server
target_version: 2.6.2 (patch; fixes only)
severity: High (commands act on the wrong session, folder or process)
related: code-review-2026-11-28-tests.md, delete-history-cleanup.md
---

# 2.6.2: exact targeting and four Critical fixes

This doc holds the design for the 2.6.2 fixes and their decisions. Test cases and review findings are in `critical-fixes-262-tests.md`. Finding IDs (F, CR) refer to `delete-history-cleanup-tests.md` and `code-review-2026-11-28-tests.md`.

## Scope

| Part | Fixes | Finding |
|------|-------|---------|
| 1 | Every tmux target names a session exactly | F1, F2 |
| 2 | Name resolution ignores unmanaged sessions and pane paths, and refuses ambiguous names | F3, F4 |
| 3 | A positional argument with a command flag is an error | CR1 |
| 4 | The stray-claude migration acts only on claude processes outside tmux | CR2 |
| 5 | `.gitignore` entries start on a new line | CR3 |
| 6 | `--uninstall` removes only what claude-mux added, and keeps the file | CR4 |

History cleanup, nested projects (CR6), and the other findings ship in later releases (`docs/ISSUES.md`).

## Verified facts

Checked on 2026-11-28 with tmux 3.8 on a private socket, at claude-mux `fb51371`.

- A bare `-t NAME` matches a longer session name by prefix.
- `-t "=NAME:"` matches exactly in `has-session`, `kill-session`, `display-message`, `show-options`, `set-option`, `capture-pane` and `send-keys`. `-t "=NAME"` fails in `show-options`, `set-option`, `capture-pane` and `send-keys`.
- `display-message` exits 0 when the target is missing, and prints the format with empty fields.
- Session names hold only letters, digits and `-` (`sanitize_session_name`), so `.` and `:` never appear in a name.
- Claude Code runs as process name `claude`. The tmux server's `ps -o comm=` value is `/opt/homebrew/bin/tmux` when claude-mux starts it.

## Design

### 1. Exact targets

- Write every `-t` that names a session as `-t "=$name:"`.
- Leave targets that are pane IDs (`$TMUX_PANE`, `%N`) unchanged.
- Keep checking `display-message` output, not its exit status.
- Literal names count too: `notify_home` targets `"=home:"`.
- `make check` fails on any `-t` on a line that calls `$TMUX_BIN` whose target is not `"=${...}:"`, `'=${...}:'`, a literal `=NAME:`, or `$TMUX_PANE`. It does not parse continued lines, clustered flags such as `-qt`, or tmux called another way; `src/` has none of these.
- `-t NAME` (attach) no longer attaches by prefix. The CHANGELOG says so.

### 2. Name resolution (`resolve_session_dir`, `src/50-restore-state.sh`)

1. No argument: the calling session, as today.
2. `home`: `BASE_DIR`, as today.
3. Collect candidates:
   - a running session with exactly that name, managed by claude-mux (`@claude-mux-managed`), that has `@claude-mux-dir`;
   - each discovered or hidden project whose session name matches.
4. Skip a candidate whose directory does not exist.
5. Compare candidates by physical path. With none, print "Cannot resolve session". With more than one, print "is ambiguous" and list the paths. Exit 1 in both cases.

A pane's current directory is never used. A session without `@claude-mux-dir` falls back to discovery.

`--start` and `--restart` stop discarding the resolver's error, so "is ambiguous" reaches the user.

### 3. `delete_command`

- Refuse when the project is `$HOME`, `BASE_DIR`, or an ancestor of `BASE_DIR`. Compare `pwd -P` values with a trailing `/`, so a symlinked `BASE_DIR` matches and `a/ba` is not an ancestor of `a/base`.
- Move the logical path to the trash. A project reached through a symlink moves the link, not its target.
- Check for the session with the exact target.

### 4. Positional argument (`src/10-flags.sh`)

- Record a positional argument when the parser sees one.
- After parsing, if one was seen and the command is not `launch`, print `Unexpected argument 'X' with FLAG` and exit 1. `set_command` stores the flag as typed.

### 5. Stray-claude migration (`launch_single_session`, `migrate_stray_sessions`)

Both blocks select processes the same way. Move the selection into one helper.

- Skip the whole block under `--dry-run`.
- Match the tmux ancestor by the basename of its command.
- Keep a process only if its first argument equals `$CLAUDE_BIN`, or its first argument's basename is `node` or `claude` and its second equals `$CLAUDE_BIN` (a direct run, `node $CLAUDE_BIN`, or a script re-executed as `claude`). This drops `claude-mux`, any path that merely starts with it, and other programs given the path, such as `less $CLAUDE_BIN`.
- Skip a process without a controlling terminal. Claude Code also runs headless without `-p` when its stdout is not a terminal (`claude --help`, 2.1.332).
- Skip a process whose arguments include `--print` or a short-flag word containing `p` (`-p`, `-pc`). CR2 names headless runs: `--autolaunch` checks `BASE_DIR` every 60 seconds and would stop a scheduled full-path `claude -p` there.

### 6. `ensure_gitignore_entry`

- If `.gitignore` is not empty and its last byte is not a newline, append a newline first.

### 7. `--uninstall` (`src/75-tip-notices.sh`)

Remove only these items:
- allow rules `Bash(X)` and `Bash(X *)`, where `X` is `claude-mux`, the literal `*/claude-mux` (older versions), or an absolute path whose last component is `claude-mux`;
- the home rules `Read(M/**)`, `Edit(M/**)`, `Write(M/**)`, and the `additionalDirectories` entry `M`, where `M` is the expanded `$HOME/.claude-mux`;
- hook objects whose command is a path ending in `claude-mux` followed by exactly one of `--on-prompt`, `--on-compact`, `--on-clear`, `--tipotd`.

Remove matching hook objects one by one; then drop entries with no hooks left, and empty event keys. Keep `permissions.defaultMode`. Write `{}` when nothing is left. Never delete the file.

### 8. Text

- `dev/SKELETON.md`: a Key Invariant for exact targets and for name resolution.
- `CHANGELOG.md`, `docs/ISSUES.md`, `dev/IMPLEMENTATION-SPEC.md` (`delete_command`, `resolve_session_dir`, uninstall).
- No injection change.

## Decisions

- 2026-11-28: targets name sessions exactly everywhere, and ambiguous names are refused (user, `ok`). Rejected: a fix at the delete sites only.
- 2026-11-28: ship these fixes first as 2.6.2 (user, `ok`).
- 2026-11-28: one target form, `=NAME:`, for every tmux command. Rejected: `=NAME` where it works, because it fails for four commands.
- 2026-11-28: keep the stray-claude migration and narrow its selection. Rejected: removing it, because npm installs, which run `node .../claude`, may depend on it. Unverified assumption: an npm-installed Claude Code keeps `$CLAUDE_BIN` visible in its arguments.
- 2026-11-28: the second-argument match requires a `node` or `claude` first argument. The first wording matched `less $CLAUDE_BIN`, contradicting the design's own intent and test T12; found in implementation.
- 2026-11-28: a stray needs a controlling terminal, and short-flag clusters with `p` count as `-p` (pre-merge review finding 1; trigger verified in `claude --help`).
- 2026-11-28: `--uninstall` keeps `permissions.defaultMode`, which `setup_default_mode` writes. Rejected: removing it, because the user may rely on the mode.
- 2026-11-28: dropped review point 11b (a running session whose name no longer matches its folder). No requirement; not Critical.
