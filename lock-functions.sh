LOCKDIR=""
PIDFILE=""

lock_init() {
    local path="${1:-}"

    if [[ -z "$path" ]]; then
        if [[ -e "/proc/$$/cwd" ]]; then
            path="$(readlink -f /proc/$$/cwd)/lock"
        else
            path="/tmp/lock-$USER"
        fi
    fi

    LOCKDIR="$path"
    PIDFILE="$LOCKDIR/pid"
}

lock_acquire() {
    mkdir "$LOCKDIR" 2>/dev/null || return 1
    echo "$$" > "$PIDFILE"
    return 0
}

lock_is_alive() {
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    [[ -n "$pid" && -e "/proc/$pid" ]]
}

lock_cleanup() {
    rm -rf "$LOCKDIR"
}

lock_try() {
    lock_init "${1:-}"

    # fast path
    if lock_acquire; then
        trap 'lock_cleanup' EXIT INT TERM
        return 0
    fi

    # stale recovery path
    if ! lock_is_alive; then
        rm -rf "$LOCKDIR"
        if lock_acquire; then
            trap 'lock_cleanup' EXIT INT TERM
            return 0
        fi
    fi

    return 1
}
