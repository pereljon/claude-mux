#!/bin/bash
# Fail on any tmux `-t` that does not name its session exactly: a bare `-t NAME`
# also matches a longer session name by prefix (dev/features/critical-fixes-262.md).
# Allowed: "=$var:", "=${var}:", '=${var}:' (generated launch scripts), a literal
# =NAME:, and "$TMUX_PANE" (a pane ID). Only lines that call $TMUX_BIN are checked.
#
#   Usage: dev/check-tmux-targets.sh <module.sh> [module.sh ...]

set -euo pipefail

if [ "$#" -eq 0 ]; then
    echo "check-tmux-targets.sh: no modules given (expected \$(MODULES))" >&2
    exit 1
fi

awk -v q="'" '
/TMUX_BIN/ {
    line = $0
    while (match(line, /(^|[ \t])-t[ \t]+[^ \t;)]+/)) {
        tok = substr(line, RSTART, RLENGTH)
        sub(/^[ \t]*-t[ \t]+/, "", tok)
        line = substr(line, RSTART + RLENGTH)
        if (tok ~ /^"=\$(\{[A-Za-z_][A-Za-z0-9_]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9]):"$/) continue
        if (tok ~ ("^" q "=\\$\\{[A-Za-z_][A-Za-z0-9_]*\\}:" q "$")) continue
        if (tok ~ /^"?=[A-Za-z0-9-]+:"?$/) continue
        if (tok == "\"$TMUX_PANE\"") continue
        printf "%s:%d: inexact tmux target: -t %s (use \"=NAME:\")\n", FILENAME, FNR, tok
        bad = 1
    }
}
END { exit bad }' "$@"
