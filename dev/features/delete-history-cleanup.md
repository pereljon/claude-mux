---
kind: feature
lifecycle: designing
feature: delete-history-cleanup
status: reviewed 2026-11-28; A4 to A6 answered; revision pending, after 2.6.2
target_version: 2.7.0 (proposed; --delete removes more data)
severity: Medium (stale history); part 3 is High (wrong folder deleted)
related: shutdown-fresh.md, self-rename.md
---

# Feature: delete removes Claude Code history; move and rename protect it

This doc holds the design and its decisions. Test cases and review findings are in `delete-history-cleanup-tests.md`.

## Problem

1. `--delete` moves the project folder to the trash and leaves its history folder. A history folder is `~/.claude/projects/<encoded path>/`. It holds the transcripts and auto memory. A project recreated at the same path resumes the old conversation and reads the old memory.
2. `--move` and `--rename` run `mv old_history new_history`. If `new_history` exists, `mv` puts the old folder inside it and exits 0. claude-mux then reports "Migrated history". The moved project sees the stale history.
3. `resolve_session_dir` matches tmux names by prefix. `--delete api`, with `api` stopped and `api-server` running, resolves to the folder of `api-server`. With `--yes`, delete then trashes that folder.

## Requirements

| ID | Requirement | Source |
|----|-------------|--------|
| R1 | Delete moves the transcripts and auto memory of the project to the trash. | User, 2026-11-28; request from `client-manager` |
| R2 | Move and rename refuse, before any change, when the destination history folder exists. | User, 2026-11-28 |
| R3 | Deleted data stays recoverable. | `--delete` documents the trash as recovery |
| R4 | Delete never removes the history of another existing folder. | `AGENTS.md` Security Context: accidental self-inflicted mistakes |
| R5 | A command acts only on the session or project that the name matches exactly. | Injection rule "act only on an exact single match" (pending approval as part of this change) |

## Verified facts

Checked on 2026-11-28 with Claude Code 2.1.332, tmux 3.8, claude-mux `fb51371`.

- Claude Code stores transcripts in `~/.claude/projects/<project>/`. `<project>` is the working directory with each non-alphanumeric character replaced by `-` (docs, `sessions.md`).
- Above 200 characters, Claude Code truncates the name and appends a hash (docs). The hash algorithm is not documented. `encode_claude_path` does not truncate.
- Auto memory lives in `<project>/memory/`. Inside a git repository, the repository root gives `<project>` (docs, `memory.md`). A subfolder project of a larger repository therefore has no memory of its own.
- Two paths that differ only in punctuation (`a-b`, `a/b`) share one history folder.
- `tmux has-session -t api` succeeds when only `api-server` runs. `has-session -t =api` fails. `display-message` needs the form `=api:` (tested on a private socket).

## Design

### 1. `delete_command` (`src/50-restore-state.sh`)

Before the folder moves:

1. Record the physical path of the project (`pwd -P`). The history folder name comes from this path.

After the folder moves to the trash, apply these rules in order. The first match keeps the history folder.

| Condition | Result |
|-----------|--------|
| No history folder | Say nothing. |
| The physical path still exists (the project folder was a symlink) | Keep, warn. |
| The encoded name is longer than 200 characters | Keep, warn. |
| Another existing folder shares the history folder | Keep, warn and name the folder. |
| None of the above | Move the history folder to the trash. |

"Another existing folder shares the history folder" is true when either check finds a directory that exists, is not the deleted path, and encodes to the same name:

- a discovered or hidden project (`discover_projects`);
- a `cwd` value in a transcript of that history folder.

The first check covers a folder that holds only memory. The second covers directories that discovery does not list.

- If the project folder fails to move, do not touch the history folder.
- Print the original path and the trash path of the history folder. Finder cannot "Put Back" an item that `mv` placed in the trash, so the user needs the original path.
- A kept folder prints `WARN:` to stderr and exits 0. A failed history move prints `WARN:` and exits 1.
- `--dry-run` prints whether the history folder would move or stay, with the reason.
- The TTY prompt reads: `Move project 'NAME' and its Claude Code history to trash? [y/N]`.
- `move_to_trash` prints nothing today. It needs to return the target path, or the caller computes it.

The same helper decides for the real run and for `--dry-run`.

### 2. `rename_move_command` (`src/75-tip-notices.sh`)

After the destination path is known, and before the session stops:

- If the old and new history names differ and the new history folder exists, print an error and exit 1. The message names the folder and says to move it aside and retry. `--force` does not override this.
- If the names are equal, skip the history step. Today `mv` fails there and prints a warning.
- The dry run reports the same refusal.

### 3. Exact name matching

Moved to 2.6.2 (`critical-fixes-262.md`), approved 2026-11-28.

- Use `has-session -t "=$name"` and `display-message -t "=$name:"`.
- In `delete_command`, use `has-session -t "=$session"`.

### 4. Text

- Injection trigger "delete this project": the confirmation says that the conversation history and memory go to the trash too. Update both launch paths through `build_system_prompt`.
- `--commands` and `--help` text for `--delete`, `--move`, `--rename`; tips 27; README; GUIDE; IMPLEMENTATION-SPEC; SKELETON; CODEMAP.

## Not covered

- `claude-mux` assumes `~/.claude`. It ignores `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_PROJECT_DIR_NAME`, and `autoMemoryDirectory`, as `--move` does today.
- Delete keeps the project entry in `~/.claude.json` (trust, allowed tools, MCP servers), the prompt lines in `history.jsonl`, and the per-session `file-history/`, `tasks/`, and `debug/` entries.
- Delete keeps the history folders of subfolders and worktrees inside the project.
- Delete keeps auto memory that a parent git repository shares.
- Deleting the session that runs the command is a separate problem (`docs/ISSUES.md`).
- `--move` still computes a wrong history name above 200 characters (`docs/ISSUES.md`).

## Decisions

- 2026-11-28: delete removes transcripts and auto memory (user). Rejected: transcripts only.
- 2026-11-28: move the history folder to the trash. Rejected: `/clear` before delete (needs a running session, leaves the old transcript and memory).
- 2026-11-28 (proposed): do not call `claude purge`. It deletes permanently. For a subfolder of a git repository, its dry run also listed the repository's `~/.claude.json` entry. For a parent folder, it listed the history of nested folders. Observed with `--dry-run` on a scratch `CLAUDE_CONFIG_DIR`.
- 2026-11-28: move and rename refuse when the destination history exists (user). Rejected: merge the folders.
- 2026-11-28 (user, `firm`): move and rename also carry the history folders of worktrees and subfolders inside the project, and run `git worktree repair` for worktrees inside it. Design pending in the revision. Rejected: renaming the root's history folder only.
