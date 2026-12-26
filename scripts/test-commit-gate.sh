#!/usr/bin/env bash
# Tests three rules of the commit gate (.claude/hooks/commit-gate.sh): a commit
# that may add more than 200 code lines needs a reviewed plan named in the
# session, and one that may add a file over 10 MB is refused, and
# pii-paths.conf excepts a personal-data rule in one folder of one repo. Fixture repos in
# a temporary workspace, synthetic transcripts.
#   /bin/bash scripts/test-commit-gate.sh [<path to commit-gate.sh>]
# The hook's neighbours (hook-bypass.awk, nvm-default.sh, pii-rules.toml) are
# copied from beside it, so a copy under test needs them there too.
# Runs under macOS /bin/bash 3.2 and bash 5.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
hook="${1:-$root/.claude/hooks/commit-gate.sh}"
hook_dir="$(cd "$(dirname "$hook")" && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -r -f -- "$tmp"' EXIT

ws="$tmp/ws"
mkdir -p "$ws/.claude/hooks" "$ws/repos/khe-meta/plans"
cp "$hook" "$ws/.claude/hooks/commit-gate.sh"
for f in hook-bypass.awk nvm-default.sh pii-rules.toml; do
    cp "$hook_dir/$f" "$ws/.claude/hooks/$f"
done
gate="$ws/.claude/hooks/commit-gate.sh"

git -C "$ws" init -q -b main
printf 'ws\n' > "$ws/README.md"
git -C "$ws" add README.md && git -C "$ws" -c user.name=T -c user.email=t@example.com commit -q -m init

printf '# Good\n\n**Status:** approved\n**Plan review:** 4 (0 dropped)\n' > "$ws/repos/khe-meta/plans/good.md"
printf '# Pending\n\n**Status:** planned\n**Plan review:** pending\n' > "$ws/repos/khe-meta/plans/pending.md"
printf '# Outside\n\n**Plan review:** 3 (0 dropped)\n' > "$ws/repos/khe-meta/outside.md"

{
    echo "repos:"
    echo "  - name: khe-meta"
    echo "    private: true"
    for i in $(seq 1 30); do
        echo "  - name: r$i"
        echo "    url: https://example.invalid/r$i.git"
        echo "    private: true"
        echo "    check: true"
    done
    echo "  - name: records"
    echo "    url: https://example.invalid/records.git"
    echo "    private: true"
    echo "    plan_gate: false"
    echo "    check: true"
    for n in demo demo2; do
        echo "  - name: $n"
        echo "    url: https://example.invalid/$n.git"
        echo "    check: true"
    done
} > "$ws/repos/repos.yaml"

next=0
# Sets r to a fresh repo, with a 400-line code file committed in it.
repo() {
    local dir
    next=$((next + 1))
    dir="$ws/repos/${1:-r$next}"
    mkdir -p "$dir"
    git -C "$dir" init -q -b main
    git -C "$dir" config user.name Test
    git -C "$dir" config user.email test@example.com
    seq 1 400 | sed 's/^/echo /' > "$dir/base.sh"
    git -C "$dir" add base.sh && git -C "$dir" commit -q -m init >/dev/null
    r="$dir"
}
lines() { seq 1 "$1" | sed 's/^/x = /'; }

review='{"type":"assistant","message":{"content":[{"type":"tool_use","id":"r","name":"Skill","input":{"skill":"code-review"}}]}}'
read_row() { jq -n -c --arg p "$1" '{type: "assistant", message: {content: [{type: "tool_use", id: "x", name: "Read", input: {file_path: $p}}]}}'; }
text_row() { jq -n -c --arg t "$1" '{type: "assistant", message: {content: [{type: "text", text: $t}]}}'; }
# transcript <name> <rows...>
transcript() { local f="$tmp/$1.jsonl"; shift; printf '%s\n' "$@" > "$f"; printf '%s' "$f"; }

fails=0
# check <name> <want exit> <repo> <command> <transcript> [<substring of output>]
check() {
    local out rc
    out="$(jq -n --arg c "$4" --arg cwd "$3" --arg t "$5" '{tool_input: {command: $c}, cwd: $cwd, transcript_path: $t}' |
        CLAUDE_PROJECT_DIR="$ws" /bin/bash "$gate" 2>&1)"
    rc=$?
    if [[ "$rc" != "$2" ]]; then
        printf 'FAIL %s: exit %s, want %s (%s)\n' "$1" "$rc" "$2" "$out"
        fails=$((fails + 1))
    elif [[ -n "${6:-}" && "$out" != *"$6"* ]]; then
        printf 'FAIL %s: output missing %s (%s)\n' "$1" "$6" "$out"
        fails=$((fails + 1))
    else
        printf 'ok   %s\n' "$1"
    fi
}

reviewed="$(transcript reviewed "$review")"
with_plan="$(transcript with-plan "$review" "$(read_row /w/repos/khe-meta/plans/good.md)")"

repo; lines 200 > "$r/a.py"; git -C "$r" add a.py
check "200 lines pass without a plan" 0 "$r" "git commit -m x" "$reviewed"
repo; lines 201 > "$r/a.py"; git -C "$r" add a.py
check "201 lines are blocked" 2 "$r" "git commit -m x" "$reviewed" "may add 201 code lines"
repo; lines 20 > "$r/a.py"; git -C "$r" add a.py; lines 300 >> "$r/a.py"
check "20 staged lines beside 300 unstaged ones are blocked" 2 "$r" "git commit -m x" "$reviewed" "may add 320"
repo; sed -n 1,50p "$r/base.sh" > "$r/b" && mv "$r/b" "$r/base.sh"; git -C "$r" add base.sh
check "350 deleted lines pass" 0 "$r" "git commit -m x" "$reviewed"
repo records; lines 300 > "$r/a.py"; git -C "$r" add a.py
check "a plan_gate: false repo passes" 0 "$r" "git commit -m x" "$reviewed"

repo; lines 300 > "$r/a.py"; git -C "$r" add a.py
check "a reviewed plan named in a Read call passes" 0 "$r" "git commit -m x" "$with_plan"
sub="$(transcript sub "$review")"
mkdir -p "${sub%.jsonl}/subagents"
read_row repos/khe-meta/plans/good.md > "${sub%.jsonl}/subagents/agent-a1.jsonl"
check "a reviewed plan named only in a subagent passes" 0 "$r" "git commit -m x" "$sub"
check "a plan with Plan review pending is blocked" 2 "$r" "git commit -m x" \
    "$(transcript pending "$review" "$(read_row /w/repos/khe-meta/plans/pending.md)")" "no tool call in this session named"
check "a plan named only in message text is blocked" 2 "$r" "git commit -m x" \
    "$(transcript text "$review" "$(text_row 'see repos/khe-meta/plans/good.md')")"
check "a name with /.. reads nothing outside the plans folder" 2 "$r" "git commit -m x" \
    "$(transcript dotdot "$review" "$(read_row /w/repos/khe-meta/plans/../outside.md)")"
check "a missing transcript blocks with the skip hint" 2 "$r" 'KHE_REVIEW_SKIP="x" git commit -m x' \
    "$tmp/none.jsonl" 'KHE_PLAN_SKIP="<reason>"'
check "an unparsable transcript blocks with the skip hint" 2 "$r" 'KHE_REVIEW_SKIP="x" git commit -m x' \
    "$(transcript garbage 'not json')" "could not be read"

check "KHE_PLAN_SKIP passes with its reason shown" 0 "$r" 'KHE_PLAN_SKIP="generated fixtures" git commit -m x' \
    "$reviewed" '"systemMessage": "commit-gate: KHE_PLAN_SKIP (generated fixtures)'
check "an empty KHE_PLAN_SKIP does not skip" 2 "$r" 'KHE_PLAN_SKIP="" git commit -m x' "$reviewed"
check "KHE_PLAN_SKIP inside -m does not skip" 2 "$r" 'git commit -m "KHE_PLAN_SKIP=x git commit"' "$reviewed"
check "all three skips together pass" 0 "$r" \
    'KHE_REVIEW_SKIP="a b" KHE_PR_SKIP=c KHE_PLAN_SKIP="d e" git commit -m x' "$tmp/none.jsonl" 'KHE_PLAN_SKIP (d e)'

repo; seq 1 5000 > "$r/package-lock.json"; git -C "$r" add package-lock.json
seq 1 900 > "$r/Cargo.lock"; git -C "$r" add Cargo.lock
check "5000 lock-file lines pass" 0 "$r" "git commit -m x" "$reviewed"
repo; lines 900 > "$r/notes.md"; git -C "$r" add notes.md
check "a large md change passes" 0 "$r" "git commit -m x" "$reviewed"
repo; lines 900 > "$r/notes.md"; git -C "$r" add notes.md && git -C "$r" commit -q -m notes
git -C "$r" mv notes.md renamed.md; printf 'one more\n' >> "$r/renamed.md"; git -C "$r" add renamed.md
check "a large md file renamed passes" 0 "$r" "git commit -m x" "$reviewed"
repo; git -C "$r" mv base.sh moved.sh
check "a code file renamed unchanged passes" 0 "$r" "git commit -m x" "$reviewed"
repo; lines 250 > "$r/new.py"
check "a large untracked code file counts" 2 "$r" "git commit -m x" "$reviewed" "may add 250"
repo; lines 300 > "$r/notes.md"$'\t'"impl.py"
check "a tab in a file name cannot hide its lines" 2 "$r" "git commit -m x" "$reviewed" "may add 300"
repo; lines 300 > "$r/notes.md"$'\n'"impl.py"
check "a newline in a file name cannot hide its lines" 2 "$r" "git commit -m x" "$reviewed" "may add 300"
repo; lines 300 > "$r/a.py"; git -C "$r" add a.py
msg_cmd='git commit -m "follows repos/khe-meta/plans/good.md"'
check "a plan named only in this commit's own command is blocked" 2 "$r" "$msg_cmd" \
    "$(transcript own-cmd "$review" "$(jq -n -c --arg c "$msg_cmd" '{type: "assistant", message: {content: [{type: "tool_use", id: "c", name: "Bash", input: {command: $c}}]}}')")"
repo; head -c 200000 /dev/urandom > "$r/blob.bin"; git -C "$r" add blob.bin
check "a binary file counts nothing" 0 "$r" "git commit -m x" "$reviewed"
repo; lines 300 > "$r/a.py"; git -C "$r" add a.py
check "the review rule still blocks first" 2 "$r" "git commit -m x" "$(transcript none-reviewed "$(read_row /w/repos/khe-meta/plans/good.md)")" \
    "no review ran in this session"
check "a plan named in an Antigravity tool_calls argument passes" 0 "$r" "git commit -m x" \
    "$(transcript antigravity "$review" '{"tool_calls":[{"name":"view_file","args":{"AbsolutePath":"\"/w/repos/khe-meta/plans/good.md\""}}]}')"

# big <file> [<extra bytes>]: a file of 10 MB plus the extra bytes.
big() { head -c $((10485760 + ${2:-1})) /dev/zero > "$1"; }
repo; big "$r/a.png" 0; git -C "$r" add a.png
check "a file of exactly 10 MB passes" 0 "$r" "git commit -m x" "$reviewed"
repo; big "$r/a.png"; git -C "$r" add a.png
check "a staged file over 10 MB is blocked, an image too" 2 "$r" "git commit -m x" "$reviewed" "over 10 MB: a.png (10 MB)"
check "KHE_SIZE_SKIP passes with its reason shown" 0 "$r" 'KHE_SIZE_SKIP="no other home" git commit -m x' \
    "$reviewed" 'KHE_SIZE_SKIP (no other home): committing a file over 10 MB'
check "an empty KHE_SIZE_SKIP does not skip" 2 "$r" 'KHE_SIZE_SKIP="" git commit -m x' "$reviewed"
rm "$r/a.png"
check "one staged and then deleted on disk is still blocked" 2 "$r" "git commit -m x" "$reviewed" "over 10 MB: a.png"
repo; big "$r/two words.stl"
check "an untracked file over 10 MB is blocked" 2 "$r" "git add 'two words.stl' && git commit -m x" "$reviewed" "two words.stl (10 MB)"
printf '*.stl\n' > "$r/.gitignore"
check "an ignored file over 10 MB passes" 0 "$r" "git commit -m x" "$reviewed"
repo; big "$r/base.sh"
check "a tracked file grown over 10 MB is blocked" 2 "$r" "git commit -m x" "$reviewed" "base.sh (10 MB)"
repo; big "$r/a.png"; git -C "$r" add a.png && git -C "$r" commit -q -m big
printf 'x\n' > "$r/note.md"; git -C "$r" add note.md
check "a large file already in git does not block other commits" 0 "$r" "git commit -m x" "$reviewed"
git -C "$r" rm -q a.png
check "removing a large file passes" 0 "$r" "git commit -m x" "$reviewed"
repo; oid="$(big /dev/stdout | git -C "$r" hash-object -w --stdin)"
printf '100644 %s 0\to\314\203.png\0' "$oid" | git -C "$r" update-index -z --index-info
check "a decomposed name only in the index is blocked" 2 "$r" "git commit -m x" "$reviewed" "over 10 MB"

# pii-paths.conf. The values are put together here, so this file does not hold one.
printf -v pair '%s.%s, %s.%s' 59 44441 24 77771
printf -v mac 'aa:bb:%s:dd:ee:ff' cc
paths="$ws/.claude/hooks/pii-paths.conf"
printf 'demo ee-gps-pair content/demo/ invented\n' > "$paths"
# planted <repo> <file> <text>: sets r to a repo with the text in a staged file.
planted() { repo "$1"; mkdir -p "$(dirname "$r/$2")"; printf '%s\n' "$3" > "$r/$2"; git -C "$r" add -- "$2"; }
planted demo content/demo/a.json "$pair"
check "an excepted rule passes in its folder" 0 "$r" "git commit -m x" "$reviewed"
check "but not in the commit message" 2 "$r" "git commit -m 'at $pair'" "$reviewed" "ee-gps-pair"
printf '%s\n' "$mac" >> "$r/content/demo/a.json"
check "another rule in that file is still blocked" 2 "$r" "git commit -m x" "$reviewed" "mac-address"
printf '%s\n' "$pair" > "$r/content/demo/a.json"
for f in a.json content/demo.json content/demo2/a.json x/content/demo/a.json; do
    mkdir -p "$(dirname "$r/$f")"; printf '%s\n' "$pair" > "$r/$f"
    check "the rule holds in $f" 2 "$r" "git commit -m x" "$reviewed" "$f line 1: ee-gps-pair"
    rm "$r/$f"
done
f='\143ontent/demo/a.json'; mkdir -p "$r/${f%/*}"; printf '%s\n' "$pair" > "$r/$f"
check "the rule holds in a folder spelled with an escape" 2 "$r" "git commit -m x" "$reviewed" "ee-gps-pair"
rm "$r/$f"
planted demo content/a.md one; printf 'one\n' > "$r/content/b.md"; mkdir -p "$r/content/demo"; printf 'one\n' > "$r/content/demo/z.md"
git -C "$r" add content && git -C "$r" commit -q -m files
rm "$r/content/a.md"; ln -s b.md "$r/content/a.md"; printf '%s\n' "$pair" >> "$r/content/b.md"; printf 'two\n' >> "$r/content/demo/z.md"
check "a file turned into a link excepts no file after it" 2 "$r" "git commit -m x" "$reviewed" "ee-gps-pair"
git -C "$r" add content
check "staged too" 2 "$r" "git commit -m x" "$reviewed" "ee-gps-pair"
planted demo2 content/demo/a.json "$pair"
check "and in another repo" 2 "$r" "git commit -m x" "$reviewed" "ee-gps-pair"
planted demo content/demo/c.json "$pair"
for line in 'demo ee-gps-pair content/demo/' 'demo ee-gps-pair / everything' 'demo ee-gps-pair content/demo no slash' '# demo ee-gps-pair content/demo/ x' ''; do
    printf '%s\n' "$line" > "$paths"
    check "no exception from '$line'" 2 "$r" "git commit -m x" "$reviewed" "ee-gps-pair"
done
rm "$paths"
check "nor without the file" 2 "$r" "git commit -m x" "$reviewed" "ee-gps-pair"

[[ $fails -eq 0 ]] || { echo "$fails failed"; exit 1; }
echo "all passed"
