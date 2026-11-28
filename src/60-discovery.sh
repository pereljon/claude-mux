# ── Migrate stray Claude sessions ─────────────────────────────────────────────
# Prints "pid<TAB>cwd" for each interactive claude process outside tmux: its first
# argument is $CLAUDE_BIN (a direct run) or its second is (node $CLAUDE_BIN), it
# has no -p/--print (a headless run), and no ancestor's command basename starts
# with tmux (ps reports the server by its full path, e.g. /opt/homebrew/bin/tmux).
stray_claude_processes() {
    local pids pid args rest first tty headless words w check_pid cmd in_tmux cwd
    pids=$(pgrep -f "$CLAUDE_BIN" 2>/dev/null) || return 0
    while IFS= read -r pid; do
        [[ -z "$pid" ]] && continue
        args=$(ps -o args= -p "$pid" 2>/dev/null) || continue
        rest="${args#* }"
        first="${args%% *}"
        first="${first##*/}"
        [[ "$args" == "$CLAUDE_BIN" || "$args" == "$CLAUDE_BIN "* \
            || ( "$args" == *" "* && ( "$first" == node || "$first" == claude ) \
                 && ( "$rest" == "$CLAUDE_BIN" || "$rest" == "$CLAUDE_BIN "* ) ) ]] || continue
        # Claude Code also runs headless without -p when stdout is not a TTY, so
        # an interactive stray is one with a controlling terminal.
        tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
        [[ -z "$tty" || "$tty" == "??" ]] && continue
        headless=false
        read -ra words <<< "$args"
        for w in "${words[@]}"; do
            [[ "$w" == --print || ( "$w" == -[!-]* && "$w" == *p* ) ]] && { headless=true; break; }
        done
        [[ "$headless" == "true" ]] && continue
        check_pid="$pid"
        in_tmux=false
        while [[ "$check_pid" -gt 1 ]]; do
            cmd=$(ps -o comm= -p "$check_pid" 2>/dev/null) || break
            if [[ "${cmd##*/}" == tmux* ]]; then
                in_tmux=true
                break
            fi
            check_pid=$(ps -o ppid= -p "$check_pid" 2>/dev/null | tr -d ' ') || break
        done
        [[ "$in_tmux" == "true" ]] && continue
        cwd=$(lsof -p "$pid" -a -d cwd -Fn 2>/dev/null | grep '^n' | cut -c2-)
        [[ -n "$cwd" ]] && printf '%s\t%s\n' "$pid" "$cwd"
    done <<< "$pids"
}

# SIGTERMs stray claude processes whose cwd is under a managed project directory,
# then lets the main loop resume them inside tmux via claude -c.
migrate_stray_sessions() {
    [[ "$DRY_RUN" == "true" ]] && return

    local found_any=false pid cwd managed is_managed

    while IFS=$'\t' read -r pid cwd; do
        [[ -z "$pid" ]] && continue

        # Migrate if cwd matches any discovered project directory
        is_managed=false
        for managed in "${PROJECT_DIRS[@]}"; do
            if [[ "$cwd" == "$managed" || "$cwd" == "$managed/"* ]]; then
                is_managed=true
                break
            fi
        done

        [[ "$is_managed" != "true" ]] && continue

        log "Migrating stray claude session (pid=$pid, cwd=$cwd) → will resume in tmux"
        kill -TERM "$pid" 2>/dev/null
        found_any=true
    done < <(stray_claude_processes)

    [[ "$found_any" == "true" ]] && sleep 2
}

# ── Ignored folder prefixes ───────────────────────────────────────────────────
# Sets IGNORE_NAME_TESTS to `-o -name 'c*'` per IGNORE_PATH_PREFIXES character,
# for appending inside a find \( ... \) -prune group. Empty when none are set.

build_ignore_name_tests() {
    IGNORE_NAME_TESTS=()
    local i
    for (( i = 0; i < ${#IGNORE_PATH_PREFIXES}; i++ )); do
        IGNORE_NAME_TESTS+=(-o -name "${IGNORE_PATH_PREFIXES:$i:1}*")
    done
}

# ── Discover Claude projects ──────────────────────────────────────────────────
# Finds all directories under BASE_DIR that contain a .claude/ subdirectory.
# Skips directories whose name starts with an IGNORE_PATH_PREFIXES character,
# with everything below them, directories containing .claudemux-ignore, and
# _-prefixed directories directly below a folder holding .claudemux-name-prefix.
# Hidden directories (starting with '.') are pruned from the search tree.

discover_projects() {
    PROJECT_DIRS=()
    HIDDEN_PROJECT_DIRS=()
    [[ ! -d "$BASE_DIR" ]] && return
    build_ignore_name_tests

    while IFS= read -r claude_dir; do
        [[ -z "$claude_dir" ]] && continue
        local project_dir
        project_dir="$(dirname "$claude_dir")"

        # Skip BASE_DIR itself if it has .claude
        [[ "$project_dir" == "$BASE_DIR" ]] && continue

        # Staging folders (_name) directly below a name-prefix marker folder
        [[ "${project_dir##*/}" == _* && -f "${project_dir%/*}/.claudemux-name-prefix" ]] && continue

        # Hidden via .claudemux-ignore: separated into HIDDEN_PROJECT_DIRS
        if [[ -f "$project_dir/.claudemux-ignore" ]]; then
            HIDDEN_PROJECT_DIRS+=("$project_dir")
            continue
        fi

        PROJECT_DIRS+=("$project_dir")
    done < <(find "$BASE_DIR" -mindepth 1 -name ".*" -not -name ".claude" -prune -o \( -false "${IGNORE_NAME_TESTS[@]}" \) -prune -o -name ".claude" -type d -print 2>/dev/null | sort)
}

# ── Ensure base directory exists ───────────────────────────────────────────────

ensure_base_dir() {
    if [[ ! -d "$BASE_DIR" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            log "WARN: $BASE_DIR does not exist — nothing to do"
            exit 0
        fi
        mkdir -p "$BASE_DIR"
    fi
}

