# Test plan: delete-history-cleanup

This doc holds the test cases, their results, and the review findings. The design is in `delete-history-cleanup.md`.

## Setup

- Run the repository build (`bash ./claude-mux`) with `HOME` set to a folder in the session's temp folder. Its config sets `BASE_DIR` under that `HOME`.
- Isolate tmux: unset `TMUX` and `TMUX_PANE`, and set `TMUX_TMPDIR` to the temp folder.
- Before the first destructive case, confirm that `--dry-run` reports only paths under the temp `HOME`.
- Fake history folders hold a transcript line with a `cwd` field and `memory/MEMORY.md`.
- Every command runs under a timeout.

## Delete

| ID | Case | Expected |
|----|------|----------|
| D1 | Stopped project with history | Folder and history in the trash; both paths printed; exit 0 |
| D2 | Running scratch session | Session stops; same as D1 |
| D3 | No history folder | Folder in the trash; no history message; exit 0 |
| D4 | `--dry-run` | Nothing moves; plan names the history folder |
| D5 | `a-b` and `a/b` both exist, delete one (project check) | History kept; `WARN` names the other folder; exit 0 |
| D6 | Same collision, other folder not discoverable, `cwd` in a transcript | History kept |
| D7 | Collided folder already gone, old `cwd` in a transcript | History moved |
| D8 | Moved project: transcripts record the old, missing path | History moved |
| D9 | Project folder is a symlink | Link in the trash; target and history kept |
| D10 | Parent directory is a symlink | History of the physical path moved |
| D11 | Encoded name longer than 200 characters | History kept; `WARN` |
| D12 | History trash name collides | Second item gets a suffix; nothing overwritten |
| D13 | History move fails (unwritable parent) | `WARN`; exit 1 |
| D14 | Protected project without `--force` | Refused; nothing moves |
| D15 | TTY prompt answered `n` | Nothing moves |
| D16 | Folder name with spaces and dots | Correct history folder moved |

## Move and rename

| ID | Case | Expected |
|----|------|----------|
| M1 | `--move`, destination history exists | Error; folder, history, and session unchanged |
| M2 | `--rename`, same | Same |
| M3 | Destination history exists, source has none | Refused |
| M4 | `--dry-run` with a destination history | Reports the refusal; exit 1 |
| M5 | `--force` with a destination history | Refused |
| M6 | Normal move and rename | History migrated, memory included |
| M7 | Old and new names encode equally (`a_b` to `a-b`) | Folder renamed; no history warning; history unchanged |

## Exact matching (if approved)

| ID | Case | Expected |
|----|------|----------|
| E1 | `--delete api`, `api` stopped, `api-server` running | Acts on `api` only; `api-server` keeps running |
| E2 | `--delete nothing`, `nothing-else` running | "Cannot resolve session"; nothing moves |
| E3 | `--hide`, `--protect`, `--rename`, `--start` with the same pair | Act on the exact name only |
| E4 | Exact running name | Resolves as before |

## Other

- `make check` and `make lint` pass.
- The injection text matches in both launch paths and the README.
- Live check after deploy, on a throwaway project: start it, delete it, recreate it at the same path, and confirm a new conversation and empty memory.

## Review findings

Design review, 2026-11-28 (Sonnet, high effort). Verdict: ready after changes. The design above and these test cases do not yet include the changes.

| ID | Finding | Outcome and reason |
|----|---------|--------------------|
| F1 | Shutdown inside delete, move, rename, or `--shutdown api` can kill `api-server` | Ask (A4). Breaks R5, which is not yet approved; Critical. Reproduced by the reviewer. |
| F2 | Other bare `tmux -t` sites hit a prefix neighbour (`--protect`, `--rename`, `--start`, `--restart`) | Ask (A4). Same as F1. |
| F3 | Delete takes its folder from the pane directory of any same-named session | Ask (A4). R4, R5; Critical. Code confirmed at `resolve_session_dir`. |
| F4 | Two folders with one session name: delete takes the first | Ask (A4). R5; Critical. Code confirmed. |
| F5 | The test tmux isolation fails: the socket path is too long, and a missing folder falls back to the real server | Fix: set `TMUX_BIN` to a wrapper with a private socket label, and assert `socket_path`. Path length confirmed. |
| F6 | Collisions by letter case and non-ASCII names are missed | Fix: R1, R4. Compare with `-ef`; encode as Claude Code does. Case and encoding confirmed. |
| F7 | The two shared-history checks have gaps and no failure rule | Fix: R4. Replace both with one filesystem walk that keeps the history when it cannot read. |
| F8 | Move and rename carry off a shared source history | Ask (A5). No requirement covers it; Critical. Code confirmed. |
| F9 | Worktrees outside the project share its memory | Fix: R4. Keep and warn when `.git/worktrees/` points outside the project. Docs confirm the sharing. |
| F10 | The keep rules cannot serve both `--dry-run` and the real run | Fix: decide before the folder moves. |
| F11 | The over-200 rule is unreachable | Fix: R1. Test the length first. |
| F12 | Delete does not confirm that every session stopped | Fix: R1. Abort when one remains. |
| F13 | Symlinked history and failed history moves are underspecified | Fix: R1, R3. Keep a symlink; print the path to move by hand. |
| F14 | Several test cases cannot run as written | Fix: AGENTS.md test rules. Isolate `PATH` and `claude`; revise D9, D10, D15; add the missing cases. |
