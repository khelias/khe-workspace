#!/usr/bin/env bash
# SessionStart hook for Antigravity: fast-forward clean main checkouts under
# repos/ via scripts/workspace.sh sync and report any repos needing attention
# or the work running now. Never blocks a session: always exits 0.
set -uo pipefail

deadline_seconds=15

empty_ok() {
    printf '{}\n'
    exit 0
}

command -v jq >/dev/null 2>&1 || empty_ok
[[ -t 0 ]] || cat >/dev/null 2>&1 || true

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd -P)" || empty_ok
common="$(git -C "$here" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || empty_ok
main="$(dirname "$common")"
[[ -x "$main/scripts/workspace.sh" ]] || empty_ok

output="$(mktemp -d)" || empty_ok
repos_pid=""
running_pid=""
cleanup() {
    local pid
    for pid in $repos_pid $running_pid; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    rm -rf -- "$output"
}
trap cleanup EXIT
trap 'cleanup; exit 0' TERM INT HUP

"$main/scripts/workspace.sh" sync >"$output/repos" 2>&1 </dev/null &
repos_pid=$!
# After the sync, since how quiet a card is is read from what it fetches.
(
    while kill -0 "$repos_pid" 2>/dev/null; do sleep 0.2; done
    exec "$main/scripts/workspace.sh" running
) >"$output/running" 2>/dev/null </dev/null &
running_pid=$!

running() { { kill -0 "$repos_pid" || kill -0 "$running_pid"; } 2>/dev/null; }

started=$SECONDS
while running && [ $((SECONDS - started)) -lt "$deadline_seconds" ]; do
    sleep 0.2
done

timed_out=
if running; then
    # TERM lets sync finish a merge in progress and release its lock.
    {
        kill -TERM "$repos_pid" "$running_pid"
        sleep 1
        kill -KILL "$repos_pid" "$running_pid"
    } 2>/dev/null
    timed_out="Session sync stopped at its ${deadline_seconds}-second limit; the lines below are what finished."
fi
wait "$repos_pid" "$running_pid" 2>/dev/null || true

msg=""
if [[ -n "$timed_out" ]]; then
    msg="$timed_out"
fi

repos_out="$(cat "$output/repos" 2>/dev/null || true)"
if [[ -n "$repos_out" ]]; then
    msg="${msg:+$msg$'\n'}$repos_out"
fi

work="$(cat "$output/running" 2>/dev/null || true)"
if [[ -n "$work" ]]; then
    work_block="Work running now (change these repos in a worktree, and for a plan ask the operator first):"$'\n'"$(printf '%s\n' "$work" | sed 's/^/  /')"
    msg="${msg:+$msg$'\n'}$work_block"
fi

if [[ -z "$msg" ]]; then
    empty_ok
fi

jq -n --arg m "$msg" '{injectSteps: [{systemMessage: {systemMessage: $m}}]}' || empty_ok
exit 0
