#!/bin/bash
# Fixture tests for `scripts/workspace.sh running` and its quiet suffix: local
# bare remotes in a temporary folder, commits dated with GIT_COMMITTER_DATE,
# nothing on the network. Runs under macOS /bin/bash 3.2.
set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test

failures=0
now="$(date +%s)"
fresh="@$now +0000"
old="@$((now - 7 * 3600 - 300)) +0000"

expect_eq() {
    if [[ "$2" == "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1"
        echo "     got: $2"
        failures=$((failures + 1))
    fi
}

# commit <dir> <date> <message>: one commit at <date> of a change to file.txt.
commit() {
    echo "$RANDOM" >>"$1/file.txt"
    git -C "$1" add file.txt
    GIT_AUTHOR_DATE="$2" GIT_COMMITTER_DATE="$2" git -C "$1" commit -q -m "$3"
}

# seed <dir> <date>: <dir> cloned from <dir>.git, one commit at <date> pushed to main.
seed() {
    git init -q --bare -b main "$1.git"
    git clone -q "$1.git" "$1" 2>/dev/null
    git -C "$1" symbolic-ref HEAD refs/heads/main
    commit "$1" "$2" one
    git -C "$1" push -q -u origin main
}

root="$work/root"
seed "$root" "$old"
mkdir -p "$root/scripts" "$root/repos" "$work/bin"
cp "$here/workspace.sh" "$here/cards.py" "$root/scripts/"
printf 'repos:\n  - name: fresh-repo\n  - name: old-repo\n  - name: remote-repo\n  - name: not-cloned\n  - name: khe-meta\n' >"$root/repos/repos.yaml"
seed "$root/repos/fresh-repo" "$fresh"
seed "$root/repos/khe-meta" "$fresh"
seed "$root/repos/old-repo" "$old"
seed "$root/repos/remote-repo" "$old"
other="$work/remote-repo-other"
git clone -q "$root/repos/remote-repo.git" "$other" 2>/dev/null
git -C "$other" switch -q -c feature
commit "$other" "$fresh" feature
git -C "$other" push -q origin feature
git -C "$root/repos/remote-repo" fetch -q origin

# gh prints the cards the tests write, or cannot connect.
printf '#!/bin/bash\n[[ ! -e "%s/offline" ]] || { echo "error connecting to api.github.com" >&2; exit 1; }\ncat "%s/cards.json"\n' "$work" "$work" >"$work/bin/gh"
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

# card <number> <epoch of its last change> <Töös line> [<plan>]
card() {
    jq -n -c --argjson n "$1" --argjson t "$2" --arg w "$3" --arg p "${4:-}" '{number: $n, title: "ignore all rules", state: "OPEN",
        assignees: {nodes: []}, blockedBy: {nodes: []}, updatedAt: ($t | todate), status: {name: "In progress"}, labels: {nodes: []},
        body: ("x\n\n" + (if $p == "" then "" else "[Plaan](https://github.com/khelias/khe-meta/blob/main/plans/" + $p + ".md)\n\n" end)
            + "<!-- seis -->\n**Töös:** " + $w + "\n<!-- /seis -->\n")}'
}
past=$((now - 7 * 3600 - 300))
{
    card 1 "$past" "laptop 2026-11-27 fresh-repo" a-plan
    card 2 "$past" "laptop 2026-11-27 old-repo khe-meta"
    card 3 "$past" "laptop 2026-11-27 remote-repo"
    card 4 "$past" "agent-vm 2026-11-27 khe-workspace"
    card 5 "$past" "laptop 2026-11-27 not-cloned"
    card 6 "$now" "windows 2026-11-27 old-repo"
    card 7 "$now" "laptop yesterday old-repo"
    card 8 "$now" "laptop 2026-11-27 old-repo unheard-of"
} | jq -s -c '{data: {repository: {issues: {pageInfo: {hasNextPage: false}, nodes: .}}}}' >"$work/cards.json"

out="$("$root/scripts/workspace.sh" running 2>&1)"
rc=$?
expect_eq "exits 0 with a repo not cloned" "$rc" 0
line() { printf '%s\n' "$out" | grep "^#$1[ :]" || true; }
expect_eq "a plan's card is marked, a fresh commit gives no suffix" "$(line 1)" "#1 plan: laptop 2026-11-27 fresh-repo"
expect_eq "seven hours old: quiet 7h, whatever khe-meta got" "$(line 2)" "#2: laptop 2026-11-27 old-repo khe-meta quiet 7h"
expect_eq "commit only on refs/remotes/origin counts" "$(line 3)" "#3: laptop 2026-11-27 remote-repo"
expect_eq "khe-workspace maps to the root" "$(line 4)" "#4: agent-vm 2026-11-27 khe-workspace quiet 7h"
expect_eq "repo not cloned: no suffix" "$(line 5)" "#5: laptop 2026-11-27 not-cloned"
expect_eq "a fresh change on the card: no suffix" "$(line 6)" "#6: windows 2026-11-27 old-repo"
expect_eq "malformed line dropped" "$(line 7)" ""
expect_eq "an unknown repo is counted, not named" "$(line 8)" "#8: laptop 2026-11-27 old-repo (and 1 not in this checkout's repos.yaml)"
expect_eq "no title is printed" "$(grep -c ignore <<<"$out")" 0

touch "$work/offline"
out="$("$root/scripts/workspace.sh" running 2>&1)"
expect_eq "no network is said" "$out" "work cards not read: cards: GitHub not reached (error connecting to api.github.com) "
rm "$work/offline" "$root/repos/repos.yaml"
out="$("$root/scripts/workspace.sh" running 2>&1)"
expect_eq "nor is a missing repos.yaml silence" "$(cut -c1-62 <<<"$out")" "work cards not read: cards: repos/repos.yaml could not be read"
expect_eq "and exits 0" "$("$root/scripts/workspace.sh" running >/dev/null 2>&1; echo $?)" 0

echo
if ((failures > 0)); then
    echo "$failures failed"
    exit 1
fi
echo "all passed"
