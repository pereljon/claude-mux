---
kind: feature
lifecycle: building
feature: status-trigger-split
status: built and tested on branch 2026-11-28; pre-merge review fixed; awaiting merge approval; ships in 2.7.0
target_version: 2.7.0 (minor; removes conversational triggers)
severity: Low (usability); the `stop` part is Medium (can stop a session the user meant to keep)
---

# Remove bare-word triggers from the session prompt

Test cases are in `status-trigger-split-tests.md`.

## Problem

The session prompt maps some single words to claude-mux commands. Users say these words in ordinary conversation, and the turn gets a claude-mux action instead of an answer.

| Bare word | Current action | Typical ordinary use |
|-----------|----------------|----------------------|
| `status` | This session's name, model, mode and context, then `claude-mux -l` | "status?" about the work the agent just did |
| `help` | `claude-mux --guide` | "help me with this" |
| `tip` | `claude-mux --tip` | rare |
| `ready` | The two-line handshake reply | "ready?" after asking the agent to prepare something |
| `stop` | Read as "stop this session" when the slash list `stop / shut down / shutdown this session` is parsed as alternatives | "stop" to halt the agent's current work |

The `stop` row is inferred from how the line parses; it has not been observed.

## Change

All edits are in `build_system_prompt` (`src/30-helpers.sh`). Both `create_claude_session` and `launch_single_session` call it, so one edit covers both launch paths.

| Old trigger | New trigger |
|-------------|-------------|
| `status` | `agent status`: report your session name, model, permission mode and context estimate; do not run `claude-mux -l`. `sessions status`: run `claude-mux -l` |
| `help` | `claude-mux help` |
| `tip / tip of the day` | `claude-mux tip / tip of the day` |
| `ready` | The user turn is exactly `Ready?`, the text claude-mux sends at launch and restart. The reply is unchanged |
| `stop / shut down / shutdown this session` | `stop this session / shut down this session` |

Add one rule next to the triggers: the bare words "status", "help", "tip", "ready" and "stop" are not claude-mux commands. Answer them as part of the conversation, and do not run claude-mux. This rule is needed because the prompt also tells Claude to infer trigger intent from any phrasing and language; without it, Claude can still map a bare word onto the nearest trigger.

The Reference lookups line `claude-mux --guide → conversational commands list (used for "help")` changes to `(used for "claude-mux help")`.

`stop session NAME`, `stop all sessions` and the other multi-word triggers are unchanged.

## Constraints

- claude-mux sends the literal text `Ready?` (`src/50-restore-state.sh`) and waits for the reply (`dev/SKELETON.md`, Key Invariants). The `ready` trigger must still match that exact turn, and the reply text must not change.

## Docs that name these triggers

Update to current behavior:
- Code: `build_system_prompt` and the Reference lookups line (`src/30-helpers.sh`); `guide()` (`src/10-flags.sh`); the tips (`src/75-tip-notices.sh`, `internal/tips.md`).
- User docs: the README "Talking to Claude" block and feature list; `docs/GUIDE.md`; `docs/FAQ.md`.
- Maintainer docs: `dev/IMPLEMENTATION-SPEC.md`; `dev/SKELETON.md`.
- Internal: `internal/FEATURES.md`; `internal/demo-script.md` and `internal/demo-driver.sh`, so a re-recorded demo uses the new phrases.
- Records: `CHANGELOG.md` under "Removed", with a note that running sessions keep the old prompt until they restart; in `docs/ISSUES.md`, mark the "Conversational trigger robustness" entry resolved by this feature.

Leave as history: the dated posts in `internal/` (`hn-post.md`, `reddit-*.md`, `producthunt-post.md`, `devto-post.md`) and other feature docs.

Translations (`translations/README.*.md`, `translations/FAQ.*.md`) follow in the 2.7.0 translation pass; `docs/ISSUES.md` tracks it.

## Decisions

- 2026-11-28 (user, `firm`): a bare "status" triggers nothing in claude-mux. Reason: it collides with ordinary questions about the agent's work.
- 2026-11-28 (user, `firm`): supersedes the 2026-06-17 direction in `docs/ISSUES.md` ("Conversational trigger robustness"), which kept bare words primary and ruled out a required prefix. The bare words collided in daily use. Rejected: that entry's option 2, a rule that asks only under contention.
- 2026-11-28 (user, `firm`): the same fix covers `help`, `tip`, `ready` and the `stop` wording. Rejected: deferring them to a later change.
- 2026-11-28: no deprecation period, although `dev/IMPLEMENTATION-SPEC.md` "Deprecation Policy" asks for one. A deprecation would keep the bare triggers working, which is the behavior the user wants gone. `CHANGELOG.md` records the change under "Removed" with a migration note. Rejected: a release in which the bare words still act and warn.
- 2026-11-28 (user, `firm`): merge to `main` when ready; release with 2.7.0. Rejected: a separate release before 2.7.0.
- 2026-11-28 (user, `firm`): "agent status" reports this session only; "sessions status" runs only `claude-mux -l`. Rejected: keeping the combined report under either name.
