# Full code review, 2026-11-28

This doc records the findings of a full review of the released code and the triage outcome of each. It holds no design; fixes get their own design docs.

## Scope and method

- Code: `fb51371` (v2.6.1), all of `src/*.sh` and `install.sh`.
- Reviewers: three Opus subagents at high effort, one per module group (lifecycle; project commands and state; config, flags, injection, migration, install).
- Probes ran in scratch folders with a scratch `HOME`, private tmux sockets, and a stub `claude`.
- Excluded: findings F1 to F14 in `delete-history-cleanup-tests.md` and the open items in `docs/ISSUES.md`.
- "Checked" marks a claim that this session confirmed in the code. Other claims rest on the reviewer's probe or reading.

## Triage rule

From `../AGENTS.md` "Review findings": fix a finding that breaks an AGENTS.md rule, or a requirement and has a trigger. Ask the user about a Critical finding with no requirement. Drop the rest.

## Critical

| ID | Finding | Evidence | Outcome and reason |
|----|---------|----------|--------------------|
| CR1 | A name typed before a command flag is dropped: `claude-mux api --shutdown --fresh` clears and stops every unprotected session | `src/10-flags.sh:358-365, 552-561`; checked | Fix: documented `--shutdown SESSION`; Security Context names bad arguments |
| CR2 | The stray-claude kill in `-d`, `--autolaunch` and `-a` sends SIGTERM to processes inside tmux and to `claude-mux` processes, also under `--dry-run` | `src/70-start-launch.sh:56-81`, `src/60-discovery.sh:10-23`; tmux `comm` is `/opt/homebrew/bin/tmux`, checked | Fix: `--dry-run` contract; IMPLEMENTATION-SPEC "not running under a tmux ancestor" |
| CR3 | `ensure_gitignore_entry` appends to a `.gitignore` without a final newline, merging `.claudemux-*` into the last line (`.env` becomes `.env.claudemux-*`) | `src/50-restore-state.sh:80`; checked | Fix: Marker-File Philosophy (auto-gitignore); exposes secrets |
| CR4 | `--uninstall` removes every permission rule and directory entry containing `claude-mux`, including the user's own, and deletes an emptied `settings.local.json` | `src/75-tip-notices.sh:471-501`; checked | Fix: documented scope "claude-mux artifacts" |
| CR5 | `--install` reconfigure rewrites the whole config with defaults and no backup; the BASE_DIR prompt defaults to `~/Claude` | `src/30-helpers.sh:276-340, 451-457` | Ask (B1): Critical; no recorded requirement for reconfigure |
| CR6 | Delete, move and rename act on nested projects without naming them; nested sessions keep running in the trash or keep stale folders | `src/60-discovery.sh:99`, `delete_command`, `rename_move_command`; reading | Ask (B2): Critical; no requirement names nested projects. Affects `client-manager`, whose clients nest under it |
| CR7 | Both launch paths pass `--permission-mode auto`; `DEFAULT_PERMISSION_MODE` only writes `settings.local.json`, which the flag overrides | `src/55-session-launch.sh:274-281`, `src/70-start-launch.sh:185, 195`; checked | Dropped 2026-11-28: the user confirmed always-auto is intended (B3) |

## Not Critical, fix

| ID | Finding | Evidence | Reason |
|----|---------|----------|--------|
| CR8 | Hidden projects are not "managed": `-l`, `--shutdown`, `--start`, `--restart`, `-s` refuse them, while the restore tick keeps relaunching them; the AGENTS.md migration skips their running sessions | `src/35-validate-deps.sh:112-122`; probe | Documented: hidden means hidden from `-L` only |
| CR9 | "Switch this session to MODE mode" kills the calling session and never relaunches it; its marker is already gone | `src/90-dispatch.sh:320-331`; probe (two reviewers) | Documented trigger |
| CR10 | `-s`, `/exit`, in-place restart, `Ready?` and `notify_home` type Enter after `pane_accepts_input`, which passes a pane with an unsent draft or a busy session | `src/90-dispatch.sh:93-97`, `src/40-shutdown.sh:49-50, 221-222`, `src/80-templates-restore.sh:155-157` | SKELETON readiness-gate invariant |
| CR11 | The wrapper's clean-exit cleanup removes `.claudemux-running`, so a restart whose relaunch fails loses the marker | `src/55-session-launch.sh:378`, `src/70-start-launch.sh:219`; probe | SKELETON invariant: restart preserves the marker |
| CR12 | The restore tick launches from a candidate list that can be minutes old, overriding a later stop, move or delete; two launchers can type into one pane | `src/80-templates-restore.sh:198-249`, `src/55-session-launch.sh:226-257`; probe for the double launch | SKELETON invariants (cleared marker is intent to stop; restarting lock) |
| CR13 | The crash-loop guard measures from tick start, so a tick longer than `AUTORESTORE_MIN_HEALTHY` never trips | `src/80-templates-restore.sh:212-249`; reading | SKELETON `autorestore_walk` |
| CR14 | Discovery descends into `.claude/`, so worktrees under `.claude/worktrees/` become projects | `src/60-discovery.sh:99`; probe | The function's stated pruning contract |
| CR15 | The permission and hook check accepts any rule containing `claude-mux`, so a new install path gets no allow rule; the hook command is unquoted | `src/50-restore-state.sh:560-595, 665-696`; probe | Design Principle "Session management is invisible" |
| CR16 | A failed update check retries on every prompt in every session | `src/75-tip-notices.sh:329-341`; reading | Documented daily check |
| CR17 | SKELETON says a named `--restart` of a protected session needs `--force`; the code bypasses protection | `src/90-dispatch.sh:156, 202-203` | AGENTS.md "State each rule in one place" (doc fix) |
| CR18 | `do_install` tells the user to pass `--force`, which no parser accepts there | `src/30-helpers.sh:426-429`, `src/10-flags.sh:602-605`; probe | Printed instruction |
| CR19 | `--dry-run --install` and `--dry-run --uninstall` run for real | `src/30-helpers.sh:335-578`, `src/75-tip-notices.sh:423` | `--dry-run` contract |
| CR20 | `./install.sh` from a clone exits 1 on success (EXIT trap under `set -e`) | `install.sh:126-129`; replica probe | Documented install method |
| CR21 | The LaunchAgent PATH lacks `~/.local/bin`, so a natively installed `claude` is not found | `src/30-helpers.sh:264-268`; install location from reviewer knowledge | `LAUNCHAGENT_MODE=home` behavior |
| CR22 | The installer's TTY test (`-r /dev/tty`) passes without a terminal, so prompts silently take defaults | `src/30-helpers.sh:409-446`; probe | `--non-interactive` contract |
| CR23 | A blank home model becomes `sonnet`, not Claude Code's default | `src/30-helpers.sh:482-498` | Documented empty value |
| CR24 | A project folder named `home` gets the reserved session name and the home identity | `src/30-helpers.sh:628-646`; reading | Documented meaning of home |
| CR25 | The injection's name rule puts "start session NAME" in no list, and "restart" only in the running list | `src/30-helpers.sh:881-882` | Documented trigger |
| CR26 | `--status`, `--hidden`, `--include-hidden` without `-L` launch and attach; `-y` is accepted without `--delete` | `src/10-flags.sh:372-381, 507`; probe | AGENTS.md "Interactive Commands" |
| CR27 | `do_install` accepts a relative BASE_DIR | `src/30-helpers.sh:496-512` | Documented type "directory path" |

## Dropped

| ID | Finding | Reason |
|----|---------|--------|
| CR28 | Failed launches (`--start`, named `--restart`, setmode) exit 0 | No requirement; not Critical |
| CR29 | The dependency check is silent outside a terminal | No requirement; not Critical |
| CR30 | A failed `mv` in move or rename leaves the session stopped | No requirement; not Critical |
| CR31 | Settings writers truncate in place; lost updates inferred, not reproduced | No requirement; uncertain |
| CR32 | `save_template_command` prints "Saved" when `cp` fails | No requirement; not Critical |
| CR33 | `set_tip_config` replaces a symlinked config with a file | No requirement; not Critical |
| CR34 | A BASE_DIR with a trailing slash lists itself as a project | No requirement; not Critical |
| CR35 | The install hint says `brew install claude` instead of the Claude Code cask | No requirement; not Critical |
| CR36 | Launch by typed `bash '<script>'` can lose keys to a shell startup prompt | Unreproduced; no requirement |
