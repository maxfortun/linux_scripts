# Shared tmux worker-pool batching. Source this file; do not execute it.
#
#   . "$(dirname "$0")/tmuxWorkers.sh"
#   tmux_batch <listfile> <command>
#
# Opens one tmux window per directory listed in <listfile> (one per line) and runs
# <command> in it, keeping at most $TMUX_WORKERS (default 5) builds running at once.
# A window counts as finished when its command exits or when the window is closed.
# Windows close by themselves on success; failed ones stay open (waiting on `read`)
# for review. Set TMUX_KEEP_OPEN=1 to keep successful windows open too.
# Progress lines show ok/failed counts; each entry is reported as it finishes.
# Blocks until all entries are finished, then prints a summary. Returns non-zero if
# any entry failed or was closed early.
#
# Compatible with bash 3.2 (macOS).

tmux_batch() {
	local list=$1 cmd=$2 workers=${TMUX_WORKERS:-5}

	if [ -z "$cmd" ] || [ ! -f "$list" ]; then
		echo "tmux_batch: usage: tmux_batch <listfile> <command>" >&2
		return 1
	fi
	case "$workers" in
		''|*[!0-9]*|0) echo "tmux_batch: TMUX_WORKERS must be a positive integer, got '$workers'" >&2; return 1 ;;
	esac

	# Resolve directories up front so a typo fails before anything is launched.
	local dirs=() d abs
	while IFS= read -r d || [ -n "$d" ]; do
		[ -z "$d" ] && continue
		if ! abs=$(cd "$d" 2>/dev/null && pwd); then
			echo "tmux_batch: directory not found: $d" >&2
			return 1
		fi
		dirs+=("$abs")
	done < "$list"

	local total=${#dirs[@]}
	if [ "$total" -eq 0 ]; then
		echo "tmux_batch: no entries in $list"
		return 0
	fi

	local state
	state=$(mktemp -d "${TMPDIR:-/tmp}/tmuxbatch.XXXXXX")
	echo "tmux_batch: $total entries, $workers workers, state in $state"

	# On success the window closes unless TMUX_KEEP_OPEN is set; on failure it waits for review.
	local hold='[ "$rc" -eq 0 ] || read'
	[ -n "$TMUX_KEEP_OPEN" ] && hold='read'

	local wids=() results=() next=0 finished=0 ok=0 failed=0 i alive last=""
	while :; do
		# Collect finished entries: done-marker present, or window no longer exists.
		alive=" $(tmux list-windows -a -F '#{window_id}' 2>/dev/null | tr '\n' ' ') "
		i=0
		while [ "$i" -lt "$next" ]; do
			if [ -z "${results[$i]}" ]; then
				if [ -f "$state/$i.done" ]; then
					results[$i]=$(cat "$state/$i.done")
				else
					case "$alive" in
						*" ${wids[$i]} "*) ;;
						*) results[$i]=closed ;;
					esac
				fi
				if [ -n "${results[$i]}" ]; then
					finished=$((finished + 1))
					if [ "${results[$i]}" = "0" ]; then
						ok=$((ok + 1))
						echo "tmux_batch: OK     $(basename "${dirs[$i]}")"
					else
						failed=$((failed + 1))
						case "${results[$i]}" in
							closed) echo "tmux_batch: FAILED $(basename "${dirs[$i]}") (window closed early)" ;;
							*) echo "tmux_batch: FAILED $(basename "${dirs[$i]}") (rc=${results[$i]}, window ${wids[$i]} left open)" ;;
						esac
					fi
				fi
			fi
			i=$((i + 1))
		done

		# Fill free worker slots.
		while [ $((next - finished)) -lt "$workers" ] && [ "$next" -lt "$total" ]; do
			d=${dirs[$next]}
			wids[$next]=$(tmux new-window -d -P -F '#{window_id}' -c "$d" -n "$(basename "$d")" \
				"( $cmd ); rc=\$?; echo \$rc > '$state/$next.done'; echo; echo '$d done (rc='\$rc')'; $hold")
			echo "tmux_batch: started $(basename "$d") in window ${wids[$next]}"
			next=$((next + 1))
		done

		local progress="[$finished/$total done: $ok ok, $failed failed | $((next - finished)) running, $((total - next)) queued]"
		if [ "$progress" != "$last" ]; then
			echo "tmux_batch: $progress"
			last=$progress
		fi

		if [ "$finished" -ge "$total" ]; then
			break
		fi
		sleep 5
	done

	# Summary
	local good=() bad=()
	i=0
	while [ "$i" -lt "$total" ]; do
		if [ "${results[$i]}" = "0" ]; then
			good+=("$(basename "${dirs[$i]}")")
		elif [ "${results[$i]}" = "closed" ]; then
			bad+=("$(basename "${dirs[$i]}") (window closed early)")
		else
			bad+=("$(basename "${dirs[$i]}") (rc=${results[$i]}, window ${wids[$i]})")
		fi
		i=$((i + 1))
	done
	rm -rf "$state"

	echo
	echo "tmux_batch: summary: $total total, ${#good[@]} ok, ${#bad[@]} failed"
	if [ "${#good[@]}" -gt 0 ]; then
		echo "tmux_batch: succeeded (${#good[@]}):"
		for d in "${good[@]}"; do echo "  $d"; done
	fi
	if [ "${#bad[@]}" -gt 0 ]; then
		echo "tmux_batch: failed (${#bad[@]}):"
		for d in "${bad[@]}"; do echo "  $d"; done
		return 1
	fi
	return 0
}
