#!/bin/bash
# SessionStart: bring the repos and the memory up to date, tidy the Mac's disk,
# then say what needs a look and which work cards are running. Never blocks a session: always exits 0.

deadline_seconds=15

common="$(git -C "${CLAUDE_PROJECT_DIR:-$PWD}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || exit 0
main="$(dirname "$common")"
[ -x "$main/scripts/workspace.sh" ] || exit 0

output="$(mktemp -d)" || exit 0
trap 'rm -rf "$output"' EXIT

"$main/scripts/workspace.sh" sync >"$output/repos" 2>&1 </dev/null &
repos_pid=$!
python3 "$main/scripts/memory-sync.py" >"$output/memory" 2>&1 </dev/null &
memory_pid=$!
"$main/scripts/disk-care.sh" >"$output/disk" 2>&1 </dev/null &
disk_pid=$!
# Cards whose day has come go back on the lists.
(
    "$(command -v python3 || command -v python)" "$main/scripts/cards.py" wake 2>/dev/null ||
        echo "(not all could be read or written)"
) >"$output/woken" </dev/null &
wake_pid=$!
# After the sync, since how quiet a card is is read from what it fetches.
(
    while kill -0 "$repos_pid" 2>/dev/null; do sleep 0.2; done
    exec "$main/scripts/workspace.sh" running
) >"$output/running" 2>/dev/null </dev/null &
running_pid=$!

running() {
    local pid
    for pid in "$repos_pid" "$memory_pid" "$disk_pid" "$wake_pid" "$running_pid"; do
        kill -0 "$pid" 2>/dev/null && return 0
    done
    return 1
}

started=$SECONDS
while running && [ $((SECONDS - started)) -lt "$deadline_seconds" ]; do
    sleep 0.2
done
if running; then
    # TERM lets the sync finish a merge in progress and release its lock. The
    # redirect also hides the notice bash prints for a job it stopped.
    {
        kill -TERM "$repos_pid" "$memory_pid" "$disk_pid" "$wake_pid" "$running_pid"
        sleep 1
        kill -KILL "$repos_pid" "$memory_pid" "$disk_pid" "$wake_pid" "$running_pid"
    } 2>/dev/null
    echo "Session sync stopped at its ${deadline_seconds}-second limit; the lines below are what finished."
fi
wait "$repos_pid" "$memory_pid" "$disk_pid" "$wake_pid" "$running_pid" 2>/dev/null

cat "$output/repos" "$output/memory" "$output/disk" 2>/dev/null

if [ -s "$output/woken" ]; then
    echo "Cards whose day has come: $(tr '\n' ' ' <"$output/woken")"
fi

if [ -s "$output/running" ]; then
    echo "Work running now (change these repos in a worktree, and for a plan ask the operator first):"
    sed 's/^/  /' "$output/running"
fi

exit 0
