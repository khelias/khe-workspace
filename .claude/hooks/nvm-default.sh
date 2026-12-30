# Sourced by the commit gate and the node-path hook: the turn and limits of a
# check, and resolve_tool_path, which sets node_bin_dir to the
# bin folder of nvm's default Node, or to "" without nvm or a usable default,
# and brew_bin_dir to Homebrew's bin, or to "" without Homebrew (agent-vm).
# The desktop app hands hooks and the Bash tool a PATH with every nvm version
# on it, oldest first, and /usr/bin before Homebrew, so python3 is macOS's
# 3.9, while a terminal runs the defaults. Runs under macOS /bin/bash 3.2 and
# bash 5.

node_bin_dir=unset
resolve_nvm_default() {
    [[ "$node_bin_dir" == unset ]] || return 0
    node_bin_dir=""
    local nvm="${NVM_DIR:-$HOME/.nvm}" v="" d key bkey=-1 i
    local f="$nvm/alias/default"
    for i in 1 2 3 4; do
        [[ -f "$f" && -r "$f" ]] || return 0
        read -r v < "$f" || [[ -n "$v" ]] || return 0
        [[ "$v" == lts/* ]] || break
        f="$nvm/alias/$v"
    done
    case "$v" in
        node|stable) set -- "$nvm/versions/node/v"* ;;
        *)
            v="${v#v}"
            [[ "$v" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || return 0
            set -- "$nvm/versions/node/v$v"{,.*}
            ;;
    esac
    for d in "$@"; do
        [[ -x "$d/bin/node" && "${d##*/v}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || continue
        key=$((10#${BASH_REMATCH[1]} * 1000000 + 10#${BASH_REMATCH[2]} * 1000 + 10#${BASH_REMATCH[3]}))
        (( key > bkey )) && node_bin_dir="$d/bin" bkey=$key
    done
    return 0
}

resolve_brew_bin() {
    brew_bin_dir="${HOMEBREW_PREFIX:-/opt/homebrew}/bin"
    [[ "$brew_bin_dir" == /* && -x "$brew_bin_dir/brew" ]] || brew_bin_dir=""
    return 0
}

# How many workers vitest gets: a third of the cores, one to four.
vitest_workers() {
    local cores n
    cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
    [[ "$cores" =~ ^[0-9]+$ ]] || cores=6
    n=$((cores / 3))
    echo $((n < 1 ? 1 : n > 4 ? 4 : n))
}

# The machine's one turn to run checks, since several sessions checking at once
# made the Mac unusable. open_turn opens the lock on descriptor 9; take_turn
# waits up to $1 seconds and fails when another gate still has it. The system
# frees it when the gate ends, however it ends. Without a lock file, lockf or
# flock there is no queue: it spares the machine, it gates nothing.
open_turn() {
    { exec 9>>"${KHE_CHECK_LOCK:-${TMPDIR:-/tmp}/khe-check-$(id -u).lock}"; } 2>/dev/null
}
take_turn() {
    if command -v flock >/dev/null 2>&1; then
        flock -w "$1" 9
    elif command -v lockf >/dev/null 2>&1; then
        lockf -s -t "$1" 9
    fi 2>/dev/null
}

# Runs one repo's check in the current folder. Not at a lower priority: on macOS
# `nice` changed nothing measurable, and under `taskpolicy -c utility` khe-study's
# timed browser tests failed.
run_check() {
    VITEST_MAX_WORKERS="${VITEST_MAX_WORKERS:-$(vitest_workers)}" bash -c "$1"
}

# The folders to put before PATH, nvm's Node first, in tool_path_prefix.
resolve_tool_path() {
    resolve_nvm_default
    resolve_brew_bin
    [[ "$node_bin_dir" == /* ]] || node_bin_dir=""
    tool_path_prefix="$node_bin_dir"
    [[ -z "$brew_bin_dir" ]] || tool_path_prefix="${tool_path_prefix:+$tool_path_prefix:}$brew_bin_dir"
    return 0
}
