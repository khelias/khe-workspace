#!/usr/bin/env bash
# Have Gemini look for defects in a change of a public repo, beside Claude's code review.
#
#   scripts/second-model-diff.sh <repo> "<what the change is for, a sentence>" [<commit or range>] [-- <path>...]
#
# It reads what is staged, or the change since a commit or in a range. It sends the diff only when repos.yaml calls
# the repo public and the personal-data scan of the commit gate and gitleaks' own rules for secrets
# find nothing in it, and keeps most of the weekly limit for other uses: at most 15 reads a day, none under 30% of the week left.
# Exit codes are second-model.sh's: 0 answered, 1 asked but no answer, 2 wrong use or not allowed
# out, 3 no second model here or its share is used up.
# When to use it: .claude/skills/second-model. Tests: scripts/test-second-model.sh.
set -euo pipefail

A_DAY=15
WEEK_LEFT=30
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
say() { echo "second-model-diff: $2" >&2; exit "$1"; }

usage='usage: scripts/second-model-diff.sh <repo> "<what it is for>" [<commit or range>] [-- <path>...]'
[ $# -ge 2 ] && [ -n "$2" ] && git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || say 2 "$usage"
repo=$1 about=$2 what=--cached
shift 2
# no option of git diff's own gets in: some read or write outside the repo
if [ $# -gt 0 ] && [ "$1" != -- ]; then
    case "$1" in -* | '') say 2 "$usage" ;; esac
    what=$1
    shift
fi
if [ $# -gt 0 ]; then
    [ "$1" = -- ] || say 2 "$usage"
    shift
fi

# the whole address of the remote, not the folder's name: a worktree has another, a stranger's repo may have ours
address() { sed -E 's#^(https://|ssh://git@|git@)github\.com[:/]##; s#\.git$##'; }
name=$(git -C "$repo" remote get-url origin 2>/dev/null | address || true)
public=$(awk '
    function flush() { if (url != "" && open) print url; url = ""; open = 0 }
    /^ *- / { flush() }
    /^ *(- )?url:/ { url = $NF }
    /^ *(- )?visibility: public *$/ { open = 1 }
    END { flush() }' "$root/repos/repos.yaml" | address)
[ -n "$name" ] && printf '%s\nkhelias/khe-workspace\n' "$public" | grep -qxF -- "$name" ||
    say 2 "${name##*/} (its remote) is not public in repos.yaml: nothing was sent"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/ignore"
# as much of the code around the change as fits
for lines in 40 15 5; do
    # uncoloured, since a colour code hides a number from the scan; a submodule is another repo
    git -C "$repo" diff --no-color --no-ext-diff --no-textconv --submodule=short "-U$lines" "$what" -- "$@" \
        ':!*package-lock.json' ':!*.min.*' ':!*.svg' > "$tmp/diff" || say 2 "git could not read that change"
    [ -s "$tmp/diff" ] || say 2 "no change to read: stage it, or name a range"
    cat > "$tmp/brief.md" <<BRIEF
You review a change before it is merged. Below is its diff with some of the code around it; what lies outside it you cannot see, so do not report that something is undefined. Find real defects that the change adds or leaves in the lines shown: inputs, states or sequences of events in which the code does the wrong thing. No style, no naming, no missing tests, no "could be clearer".

Answer with at most 5 lines, the most serious first, fewer when there are fewer, "none" when there are none:
file:line | what goes wrong and in exactly which sequence | sure or doubtful

What the change is for: $about

BRIEF
    cat "$tmp/diff" >> "$tmp/brief.md"
    [ "$(wc -c < "$tmp/brief.md")" -gt 30000 ] || break
done
[ "$(wc -c < "$tmp/brief.md")" -le 30000 ] || say 2 "the change is over 30 KB: name its riskiest files after --"

command -v gitleaks >/dev/null || say 2 "gitleaks is missing, so the diff cannot be scanned: nothing was sent"
# the gate's rules know personal data only; gitleaks' own know secrets
clean() {
    (cd "$tmp" && env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML gitleaks stdin "$@" --gitleaks-ignore-path "$tmp/ignore" --redact --no-banner --no-color \
        --log-level error --ignore-gitleaks-allow < "$tmp/brief.md" >/dev/null 2>&1)
}
clean --config "$root/.claude/hooks/pii-rules.toml" && clean ||
    say 2 "the scan found personal data or a secret, or could not run: nothing was sent"

PATH="$PATH:$HOME/.gemini/bin"
command -v agy >/dev/null || say 3 "no second model here: Antigravity's agy is not installed"
left=$(agy usage < /dev/null 2>/dev/null | sed -nE 's/^Gemini Models.*Weekly Limit Remaining[^0-9]*([0-9]+)%.*/\1/p' | head -n 1 || true)
[ -n "$left" ] || say 3 "Gemini's limit could not be read"
[ "$left" -ge "$WEEK_LEFT" ] || say 3 "$left% of Gemini's week is left, kept for other uses"
counts=${XDG_CACHE_HOME:-$HOME/.cache}/khe/second-model
mkdir -p "$counts"
today=$counts/$(date +%F)
[ "$( (cat "$today" 2>/dev/null || true) | wc -l)" -lt "$A_DAY" ] || say 3 "today's $A_DAY reads are used"
echo "$name" >> "$today"

"$here/second-model.sh" "$tmp/brief.md"
