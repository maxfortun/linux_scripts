LOCKDIR=""
PIDFILE=""

# -----------------------------
# Get caller script (robust)
# -----------------------------
lock_get_caller() {
    local i src

    # Walk call stack from outermost to innermost
    for ((i=${#BASH_SOURCE[@]}-1; i>=0; i--)); do
        src="${BASH_SOURCE[$i]}"

        # skip this library file
        [[ "$src" == "${BASH_SOURCE[0]}" ]] && continue

        # skip bash internals
        [[ "$src" == "bash" ]] && continue

        # skip empty frames
        [[ -z "$src" ]] && continue

        echo "$src"
        return 0
    done

    # fallback
    echo "$0"
}

# -----------------------------
# Init lock path
# -----------------------------
lock_init() {
    local path="${1:-}"

    local caller cmd dir

    caller="$(lock_get_caller)"
    cmd="$(basename "$caller")"

    dir="$(cd "$(dirname "$caller")" 2>/dev/null && pwd || true)"

    if [[ -n "$dir" ]]; then
        path="${dir}/${cmd}.lock"
    else
        path="/tmp/${cmd}.lock"
    fi

    LOCKDIR="$path"
    PIDFILE="$LOCKDIR/pid"
}

# -----------------------------
# Acquire lock (atomic)
# -----------------------------
lock_acquire() {
    mkdir "$LOCKDIR" 2>/dev/null || return 1
    echo "$$" > "$PIDFILE"
    return 0
}

# -----------------------------
# Check if PID is still alive
# -----------------------------
lock_is_alive() {
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null || true)"

    [[ -n "$pid" && -e "/proc/$pid" ]]
}

# -----------------------------
# Cleanup
# -----------------------------
lock_cleanup() {
    rm -rf "$LOCKDIR"
}

# -----------------------------
# Main API
# -----------------------------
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
