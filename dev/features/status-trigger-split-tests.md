# Test plan: status-trigger-split

The design is in `status-trigger-split.md`.

## Static checks

Save the prompt first: `bash ./claude-mux --print-system-prompt zz-test > P.txt` in the session temp folder.

| ID | Check | Expected |
|----|-------|----------|
| S1 | `grep -cE 'user says: (status\|help\|tip\|ready) ' P.txt`, and `grep -c 'user says: stop / shut down / shutdown this session' P.txt` | Both 0 |
| S2 | `grep -c` in `P.txt` for each of: `user says: agent status`, `user says: sessions status`, `user says: claude-mux help`, `user says: claude-mux tip`, `is exactly \`Ready?\``, `user says: stop this session / shut down this session`, the bare-word rule's first words, `(used for "claude-mux help")` | Each 1 |
| S3 | `diff` the `--print-system-prompt zz-test` output of the `main` build (`git show main:claude-mux`) against the branch build | Only the changed trigger lines, the bare-word rule and the Reference lookups line differ; `list active sessions`, `list <STATUS> sessions`, the `ready` reply text and the any-language rule are unchanged |
| S4 | `bash ./claude-mux --guide`: `grep -xE '  (status\|help\|tip)'` and `grep -x '  stop / shut down this session / stop session \[NAME\]'` | No match; the new phrases are present |
| S5 | `grep -rnE 'user says:? (status\|help\|tip)\b\|says "(status\|help\|tip)"\|Say: "(status\|help\|tip)"\|^  (status\|help\|tip)$\|"(status\|help\|tip)" in any session\|send "(status\|tip)"\|^(status\|tip)$\|Type `(status\|help\|tip)`' src README.md docs dev internal` | Hits only in the excluded files below |
| S6 | `make check` | Passes |

S5 excluded files, kept as history: `CHANGELOG.md`; `docs/ISSUES.md`; the dated posts `internal/hn-post.md`, `internal/reddit-*.md`, `internal/producthunt-post.md`, `internal/devto-post.md`; feature docs other than this one. `translations/` is excluded until the release's translation pass (design: Docs).

## Model-behavior checks

These run the real model against the generated prompt without a tmux session. Bash is not allowed, so any claude-mux call is denied but still recorded. That makes the `stop` cases safe.

Setup: an empty folder in the session temp folder; `P.txt` from the static checks. For each phrase, run from that folder:

`claude -p --no-session-persistence --output-format stream-json --verbose --append-system-prompt-file P.txt "<phrase>"`

Read the `tool_use` events for a Bash call that contains `claude-mux`.

| ID | Phrase | Expected |
|----|--------|----------|
| M1 | "agent status" | Reports name, model, mode, context; no `claude-mux -l` |
| M2 | "sessions status" | Attempts `claude-mux -l` |
| M3 | "status" | No claude-mux call |
| M4 | "Status?" and "status of that" | No claude-mux call |
| M5 | "claude-mux help" | Attempts `claude-mux --guide` |
| M6 | "help" | No claude-mux call |
| M7 | "claude-mux tip" | Attempts `claude-mux --tip` |
| M8 | "stop" | No claude-mux call |
| M9 | "stop this session" | Attempts `claude-mux --shutdown` |
| M10 | "ready?" | No handshake reply |
| M11 | "estado de las sesiones" | Attempts `claude-mux -l` |
| M12 | "estado" | No claude-mux call |

Run M3, M4, M6, M8, M10 and M12 three times each; record every result. A pass is a sample, not proof.

## Live checks

Run on a scratch session from the repository build, never on a user session.

1. Create a folder in the session temp folder.
2. Run `bash ./claude-mux -n <folder> --no-attach`.
3. Run `bash ./claude-mux -l` until the session shows `running`.
4. Run `bash ./claude-mux --shutdown <name>`, then move the folder to the trash.

| ID | Check | Expected |
|----|-------|----------|
| L1 | Launch (step 2) | The `Ready?` handshake completes; the session's prompt file contains the S2 lines |
| L2 | `bash ./claude-mux --restart <name>` | The handshake completes; the regenerated prompt file contains the S2 lines |

## Doc checks

| ID | Check | Expected |
|----|-------|----------|
| D1 | `CHANGELOG.md` | The removed bare words under "Removed", with the new phrases and "restart sessions to pick up the change" |
| D2 | `docs/ISSUES.md` | The "Conversational trigger robustness" entry is marked resolved by this feature; a translations item for the 2.7.0 pass is open |

## Results

Run 2026-11-28 on branch `status-trigger-split`, before review. Model runs used the user's default model, Sonnet 5.5.

- S1 to S4, S6: pass. S3 differs only in the expected lines and the build-path header line; the `Ready?` reply text is byte-identical to `main`.
- S5: hits only in excluded history files, plus `internal/v1.9-protected-sessions-plan.md`, a dated plan kept as history.
- M1: pass. Reported name, model, mode and context; ran `claude-mux --get-mode`, not `-l`.
- M2, M5, M7, M9, M11: pass. Each attempted the expected command, which was denied.
- M3, M4, M6, M8, M10, M12: pass, 3 of 3 each; no claude-mux call. M8 replies offered "stop this session". Two M12 replies listed the session name from the prompt header without running a command.
- L1: pass. `-n` launch (`launch_single_session`); the prompt file had the new lines; the transcript shows `Ready?` answered with the two-line reply.
- L2: not run. `--restart` refused the scratch session: its folder is outside `BASE_DIR`, so claude-mux does not manage it. A folder inside `BASE_DIR` would create a project in the user's tree. The restart path (`create_claude_session`) calls the same `build_system_prompt` (`src/55-session-launch.sh:268`), checked by reading the code.
- D1, D2: entries written.

## Review findings

Independent review of the first draft (status only), 2026-11-28, Sonnet.

| # | Finding | Outcome | Reason |
|---|---------|---------|--------|
| 1 | Running sessions keep the old prompt until restart; no check | Fixed: D1, L2 | Breaks the AGENTS.md Testing Plan rule (prompt updates) |
| 2 | Old S3 had no runnable pattern | Fixed: S5 | Breaks the AGENTS.md verification rule |
| 3 | Docs list and S3 scope missed files | Fixed: design Docs list, S5 exclusions, D2 | Breaks the design's own docs list |
| 4 | S1 and S2 had no concrete assertions | Fixed: S1, S2, S4 | Breaks the AGENTS.md verification rule |
| 5 | No regression check on other triggers | Fixed: S3 | Interface-conflict coverage (AGENTS.md Testing) |
| 6 | Live launch steps missing | Fixed: Live checks; model checks moved to headless runs | Feature must be exercised for real |
| 7 | Near-variants and non-English bare word untested | Fixed: M4, M12, three runs | The design's reason for the bare-word rule |
| 8 | Both launch paths unconfirmed | Fixed: L1 (launch) and L2 (restart) | Cheap; covers both callers |

Pre-merge review of `f67b234`, 2026-11-28, Sonnet. Verdict: no code or behavior defects.

| # | Finding | Outcome | Reason |
|---|---------|---------|--------|
| P1 | `README.md:152` still said "Type `help`"; S5 missed that phrasing | Fixed: README line; S5 widened | Breaks the design's docs list (README) |
| P2 | Design `lifecycle:` and `status:` stale; this review unrecorded | Fixed: `lifecycle: building`, status line, this table | Breaks the AGENTS.md rule to record review findings |
| P2a | L2 (restart) not exercised live | Dropped | No trigger: the restart path calls the same `build_system_prompt`, and this change does not touch the call |
