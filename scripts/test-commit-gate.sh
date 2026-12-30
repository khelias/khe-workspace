#!/usr/bin/env bash
# Tests five rules of the commit gate (.claude/hooks/commit-gate.sh): a commit
# that may add more than 200 code lines needs a reviewed plan named in the
# session, one that may add a file over 10 MB is refused, pii-paths.conf
# excepts a personal-data rule in one folder of one repo, a code commit needs a
# work card this session started that runs on this machine, and one that may add
# Estonian text needs the eesti-keel skill used in the session. Fixture
# repos in a temporary workspace, synthetic transcripts, a made-up gh and uname.
#   /bin/bash scripts/test-commit-gate.sh [<path to commit-gate.sh>]
# The hook's neighbours (hook-bypass.awk, estonian-lines.awk and so on) are
# copied from beside it, so a copy under test needs them there too.
# Runs under macOS /bin/bash 3.2 and bash 5.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
hook="${1:-$root/.claude/hooks/commit-gate.sh}"
hook_dir="$(cd "$(dirname "$hook")" && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -r -f -- "$tmp"' EXIT
# The machine's own check queue must not hold a test up.
export KHE_CHECK_LOCK="$tmp/check.lock"

ws="$tmp/ws"
mkdir -p "$ws/.claude/hooks" "$ws/repos/khe-meta/plans"
cp "$hook" "$ws/.claude/hooks/commit-gate.sh"
for f in hook-bypass.awk estonian-lines.awk nvm-default.sh pii-rules.toml; do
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
    for i in $(seq 1 110); do
        echo "  - name: r$i"
        echo "    url: https://example.invalid/r$i.git"
        echo "    private: true"
        echo "    check: true"
    done
    for n in slow1 slow2 slow3; do
        echo "  - name: $n"
        echo "    url: https://example.invalid/$n.git"
        echo "    private: true"
        echo "    check: [ ! -e '$tmp/hang' ] || { touch '$tmp/hung'; exec sleep 8; }; echo in >> '$tmp/turns'; sleep 0.4; echo out >> '$tmp/turns'"
    done
    echo "  - name: no-check"
    echo "    url: https://example.invalid/no-check.git"
    echo "    private: true"
    echo "  - name: records"
    echo "    url: https://example.invalid/records.git"
    echo "    private: true"
    echo "    plan_gate: false"
    echo "    check: true"
    echo "  - name: khe-bunny-tales"
    echo "    url: https://example.invalid/khe-bunny-tales.git"
    echo "    private: true"
    echo "    plan_gate: false"
    echo "    check: true"
    echo "  - name: khe-makett"
    echo "    url: https://example.invalid/khe-makett.git"
    echo "    private: true"
    echo "    check: true"
    for n in demo demo2; do
        echo "  - name: $n"
        echo "    url: https://example.invalid/$n.git"
        echo "    check: true"
    done
} > "$ws/repos/repos.yaml"

export XDG_STATE_HOME="$tmp/state" # the Estonian rule's log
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
# anti_row <tool> <argument> <value>: an Antigravity call, its value JSON-encoded.
anti_row() { jq -n -c --arg t "$1" --arg a "$2" --arg v "$3" '{tool_calls: [{name: $t, args: {($a): ($v | tojson)}}]}'; }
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
    "$(transcript antigravity "$review" "$(anti_row view_file AbsolutePath /w/repos/khe-meta/plans/good.md)")"

# Paths as Windows writes them: once escaped, and doubled in an Antigravity argument.
check "a plan path with backslashes passes" 0 "$r" "git commit -m x" \
    "$(transcript win "$review" "$(read_row 'C:\khe\repos\khe-meta\plans\good.md')")"
check "an Antigravity plan path with backslashes passes" 0 "$r" "git commit -m x" \
    "$(transcript win-anti "$review" "$(anti_row view_file AbsolutePath 'C:\khe\repos\khe-meta\plans\good.md')")"
check "one with doubled backslashes passes" 0 "$r" "git commit -m x" \
    "$(transcript win-double "$review" "$(read_row 'C:\\khe\\repos\\khe-meta\\plans\\good.md')")"
printf '**Plan review:** 1\n' > "$ws/repos/khe-meta/plans/ngood.md"
n=0
for p in 'C:\plans\pending.md' 'C:\myplans\good.md' 'C:\plans\old\good.md' 'C:\plans\..\good.md' 'C:\plans\good.md.bak' \
    'plans\\\good.md' 'plans\/good.md' 'plans good.md' $'the plans\ngood.md'; do
    n=$((n + 1))
    check "no plan in $(printf %q "$p")" 2 "$r" "git commit -m x" "$(transcript "win-no$n" "$review" "$(read_row "$p")")" "no tool call in this session named"
    check "nor from Antigravity" 2 "$r" "git commit -m x" "$(transcript "anti-no$n" "$review" "$(anti_row view_file AbsolutePath "$p")")" "no tool call in this session named"
done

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

# The card rule. gh is a script that prints cards.json, or fails as gh-fails says.
bin="$tmp/bin"; mkdir -p "$bin" "$ws/scripts"
cp "$root/scripts/cards.py" "$ws/scripts/cards.py"
cat > "$bin/gh" <<EOF
#!/bin/bash
if [[ -s "$tmp/gh-fails" ]]; then
    read -r rc said < "$tmp/gh-fails"
    echo "\$said" >&2; exit "\$rc"
fi
cat "$tmp/cards.json"
EOF
chmod +x "$bin/gh"
# system <uname -s> [<uname -n>]: the machine the gate sees.
system() { printf '#!/bin/sh\n[ "$1" = -n ] && echo "%s" || echo "%s"\n' "${2:-host}" "$1" > "$bin/uname"; chmod +x "$bin/uname"; }
system Darwin
PATH="$bin:$PATH"
# card <number> <status> <plan or -> <repo>...: one issue as gh prints it, on
# the laptop or on $machine.
card() {
    local n="$1" s="$2" p="$3"; shift 3
    jq -n -c --argjson n "$n" --arg s "$s" --arg p "$p" --arg m "${machine:-laptop}" '{number: $n, title: "t", state: "OPEN", assignees: {nodes: []}, blockedBy: {nodes: []},
        updatedAt: "2026-12-27T10:00:00Z", status: {name: $s}, labels: {nodes: ($ARGS.positional | map({name: ("repo:" + .)}))},
        body: ("x\n\n" + if $p == "-" then "" else "[Plaan](https://github.com/khelias/khe-meta/blob/main/plans/" + $p + ".md)" end
            + "\n\n<!-- seis -->\n**Töös:** " + $m + " 2026-12-27 " + ($ARGS.positional | join(" ")) + "\n<!-- /seis -->\n")}' --args "$@"
}
cards() { printf '%s\n' "$@" | jq -s -c '{data: {repository: {issues: {pageInfo: {hasNextPage: false}, nodes: .}}}}' > "$tmp/cards.json"; }
bash_row() { jq -n -c --arg c "$1" '{type: "assistant", message: {content: [{type: "tool_use", id: "b", name: "Bash", input: {command: $c}}]}}'; }
# started <name> <n>...: a reviewed session that started those cards.
started() {
    local name="$1" rows=("$review") n; shift
    for n in "$@"; do rows+=("$(bash_row "python3 scripts/cards.py start $n laptop r1")"); done
    transcript "$name" "${rows[@]}"
}
: > "$tmp/gh-fails"
yaml="$ws/repos/repos.yaml"; cp "$yaml" "$tmp/yaml-off"
{ echo "cards: true"; cat "$tmp/yaml-off"; } > "$tmp/yaml-on"; cp "$tmp/yaml-on" "$yaml"

repo; rn="${r##*/}"; lines 5 > "$r/a.py"; git -C "$r" add a.py
cards "$(card 7 'In progress' - "$rn")" "$(card 8 'In progress' - other)" "$(card 9 Backlog - "$rn")" "$(card 77 'In progress' - "$rn")"
check "a running card this session started passes" 0 "$r" "git commit -m x" "$(started s7 7)"
check "no card is blocked" 2 "$r" "git commit -m x" "$reviewed" "no work card started in this session"
check "a card another session started is blocked" 2 "$r" "git commit -m x" "$(started s78 78)" "no work card started"
check "a card that no longer runs is blocked" 2 "$r" "git commit -m x" "$(started s9 9)" "no work card started"
check "a start with the number quoted passes" 0 "$r" "git commit -m x" \
    "$(transcript quoted "$review" "$(bash_row "python3 scripts/cards.py start '#7' laptop r1")")"
check "a card for another repo is blocked" 2 "$r" "git commit -m x" "$(started s8 8)" "is running for $rn"
check "of two cards in turn the running one counts" 0 "$r" "git commit -m x" "$(started s97 9 7)"
check "a start in the same call is blocked" 2 "$r" "python3 scripts/cards.py start 7 laptop $rn && git commit -m x" \
    "$(transcript same "$review" "$(bash_row "python3 scripts/cards.py start 7 laptop $rn && git commit -m x")")" "no work card started"
check "a start only written about is blocked" 2 "$r" "git commit -m x" "$(transcript told "$review" "$(text_row 'cards.py start 7')")" "no work card started"
sub="$(transcript card-sub "$review")"; mkdir -p "${sub%.jsonl}/subagents"
bash_row 'python3 "/w/scripts/cards.py" start #7 laptop r1' > "${sub%.jsonl}/subagents/agent-a1.jsonl"
check "a start in a subagent, quoted, with # passes" 0 "$r" "git commit -m x" "$sub"
check "an Antigravity start passes" 0 "$r" "git commit -m x" \
    "$(transcript card-anti "$review" "$(anti_row run_command CommandLine 'python3 scripts/cards.py start 7 laptop r1')")"
check "an Antigravity file that only names a start is blocked" 2 "$r" "git commit -m x" \
    "$(transcript card-doc "$review" "$(anti_row write_to_file CodeContent 'python3 scripts/cards.py start 7 laptop r1')")" "no work card started"
# ran <name> <command>: a reviewed session that ran it. anti_ran: in Antigravity.
ran() { transcript "$1" "$review" "$(bash_row "$2")"; }
anti_ran() { transcript "$1" "$review" "$(anti_row run_command CommandLine "$2")"; }
start="python3 scripts/cards.py start"
n=0
for c in "--anyway 'its session is gone' 7 laptop r1" '--anyway "a \"dead\" one, 9 laptop" #7 laptop r1' "--anyway=gone '7' laptop r1" \
    $'--anyway "gone" \\\n  7 laptop r1' '--anyway "it'"'"'s gone" 7 laptop r1'; do
    n=$((n + 1))
    check "start $(printf %q "$c") counts" 0 "$r" "git commit -m x" "$(ran "any$n" "$start $c")"
    check "in Antigravity too" 0 "$r" "git commit -m x" "$(anti_ran "anti-any$n" "$start $c")"
done
for c in '--anyway "after 7 laptop" 9 laptop r1' '--anyway 7 9 laptop r1' '--anyway x; echo 7 laptop' '--dropped 7 laptop r1'; do
    n=$((n + 1))
    check "start $(printf %q "$c") does not start #7" 2 "$r" "git commit -m x" "$(ran "any$n" "$start $c")" "no work card started"
    check "nor in Antigravity" 2 "$r" "git commit -m x" "$(anti_ran "anti-any$n" "$start $c")" "no work card started"
done

# The card's machine, against the one the gate runs on.
cards "$(machine=windows card 7 'In progress' - "$rn")" "$(machine=windows card 8 'In progress' - other)"
check "a card another machine holds is blocked and names it" 2 "$r" "git commit -m x" "$(started s7 7)" "#7 runs on windows"
check "also when the start named that machine" 2 "$r" "git commit -m x" "$(ran as-win "$start 7 windows r1")" "this is laptop"
check "one for another repo is not named" 2 "$r" "git commit -m x" "$(started s8 8)" "no work card started"
cards "$(machine=windows card 7 'In progress' - "$rn")" "$(card 9 'In progress' - "$rn")"
check "a second card held here passes" 0 "$r" "git commit -m x" "$(started s79 7 9)"
for s in MINGW64_NT-10.0-26100 MSYS_NT-10.0-26100; do
    system "$s" KAIDO-PC
    check "$s is windows" 0 "$r" "git commit -m x" "$(ran as-win "$start 7 windows r1")"
    check "and not laptop" 2 "$r" "git commit -m x" "$(started s9 9)" "#9 runs on laptop"
done
cards "$(machine=agent-vm card 7 'In progress' - "$rn")" "$(card 9 'In progress' - "$rn")"
system Linux agent-vm
check "a Linux named agent-vm is agent-vm" 0 "$r" "git commit -m x" "$(ran as-vm "$start 7 agent-vm r1")"
check "and not laptop" 2 "$r" "git commit -m x" "$(started s9 9)" "#9 runs on laptop"
# A machine it does not know goes by the one the session's own start named.
system Linux runner-1
check "an unknown machine passes as the one its start named, and says so" 0 "$r" "git commit -m x" "$(ran as-vm "$start 7 agent-vm r1")" "not one the gate knows"
check "with --anyway between number and machine" 0 "$r" "git commit -m x" "$(ran vm-any "$start 7 --anyway 'so 9' agent-vm r1")"
check "but not when another holds the card" 2 "$r" "git commit -m x" "$(started s7 7)" "#7 runs on agent-vm"
check "nor when its start named no machine it can read" 2 "$r" "git commit -m x" "$(ran vm-var "$start 7 \$M r1")" "#7 runs on agent-vm"
system Darwin
cards "$(card 7 'In progress' - "$rn")" "$(card 8 'In progress' - other)" "$(card 9 Backlog - "$rn")" "$(card 77 'In progress' - "$rn")"
check "KHE_CARD_SKIP passes with its reason shown" 0 "$r" 'KHE_CARD_SKIP="an emergency" git commit -m x' "$reviewed" 'KHE_CARD_SKIP (an emergency): committing without a work card'
check "an empty KHE_CARD_SKIP does not skip" 2 "$r" 'KHE_CARD_SKIP="" git commit -m x' "$reviewed" "no work card started"
check "an unreadable transcript is blocked with the skip hint" 2 "$r" 'KHE_REVIEW_SKIP="x" git commit -m x' "$tmp/none.jsonl" 'KHE_CARD_SKIP="<reason>"'
echo "1 error connecting to api.github.com" > "$tmp/gh-fails"
check "without GitHub it passes and says so" 0 "$r" "git commit -m x" "$reviewed" "GitHub was not reached"
echo "4 To get started with GitHub CLI, please run:  gh auth login" > "$tmp/gh-fails"
check "without a login it is blocked with the way out" 2 "$r" "git commit -m x" "$(started s7 7)" "gh auth login"
echo "1 gh: API rate limit exceeded (HTTP 403)" > "$tmp/gh-fails"
check "another GitHub error is blocked" 2 "$r" "git commit -m x" "$(started s7 7)" "rate limit"
: > "$tmp/gh-fails"
printf 'x\n' > "$r/n.md"; git -C "$r" reset -q; rm "$r/a.py"; git -C "$r" add n.md
check "a docs commit needs no card" 0 "$r" "git commit -m x" "$reviewed"
lines 300 > "$r/a.py"; git -C "$r" add a.py
cards "$(card 7 'In progress' good "$rn")" "$(card 8 'In progress' other-plan "$rn")" "$(card 9 'In progress' - "$rn")"
plan_and() { local f; f="$(started "$1" "$2")"; read_row /w/repos/khe-meta/plans/good.md >> "$f"; printf '%s' "$f"; }
check "a large commit under its plan's card passes" 0 "$r" "git commit -m x" "$(plan_and p7 7)"
check "under another plan's card it is blocked" 2 "$r" "git commit -m x" "$(plan_and p8 8)" "commit under the card that names it"
check "under a card with no plan too" 2 "$r" "git commit -m x" "$(plan_and p9 9)" "commit under the card that names it"
check "a card skip leaves the plan rule as it was" 0 "$r" 'KHE_CARD_SKIP="x" git commit -m x' "$with_plan"
printf 'echo x\n' > "$ws/tool.sh"; printf 'repos/\n.claude/\nscripts/\n' > "$ws/.gitignore"
cards "$(card 7 'In progress' - khe-workspace)"
check "the root is khe-workspace on a card" 0 "$ws" "git commit -m x" "$(started s7 7)"
rm "$ws/tool.sh" "$ws/.gitignore"
r="$ws/repos/records"; lines 5 > "$r/b.py"
check "a plan_gate: false repo needs no card" 0 "$r" "git commit -m x" "$reviewed"
cp "$tmp/yaml-off" "$yaml"
repo; lines 5 > "$r/a.py"; echo "4 gh auth login" > "$tmp/gh-fails"
check "without cards: true the rule is off" 0 "$r" "git commit -m x" "$reviewed"

# The Estonian rule. est <want exit> <name> <file> <text> [<transcript>]: a
# fresh repo whose commit adds the file with the text.
skill_row='{"type":"assistant","message":{"content":[{"type":"tool_use","id":"e","name":"Skill","input":{"skill":"eesti-keel"}}]}}'
with_skill="$(transcript with-skill "$review" "$skill_row")"
est() {
    repo
    mkdir -p "$r/$(dirname "$3")"; printf '%s\n' "$4" > "$r/$3"; git -C "$r" add "$3"
    check "$2" "$1" "$r" "git commit -m x" "${5:-$reviewed}" "$([[ "$1" -eq 0 ]] || echo "did not use the eesti-keel skill")"
}
est 2 "two words with õ, ä, ö or ü are blocked" a.ts "x = 'Mängi veel'"
check "KHE_ESTONIAN_SKIP passes with its reason shown" 0 "$r" 'KHE_ESTONIAN_SKIP="a quote" git commit -m x' "$reviewed" 'KHE_ESTONIAN_SKIP (a quote): committing Estonian text'
check "an empty KHE_ESTONIAN_SKIP does not skip" 2 "$r" 'KHE_ESTONIAN_SKIP="" git commit -m x' "$reviewed" "eesti-keel"
check "an unreadable transcript is blocked with the skip hint" 2 "$r" 'KHE_REVIEW_SKIP="x" git commit -m x' "$tmp/none.jsonl" 'KHE_ESTONIAN_SKIP="<reason>"'
log="$tmp/state/khe/estonian-gate.log"
if [[ "$(cut -f2 "$log" 2>/dev/null | tr '\n' ,)" == "stop,skip (a quote),stop,stop," ]] &&
    grep -q 'a.ts:1$' "$log" && ! grep -q veel "$log"; then
    echo "ok   each stop and skip is a line in the log, without the text"
else
    echo "FAIL the log: $(cat "$log" 2>&1)"; fails=$((fails + 1))
fi
touch "$tmp/nodir"
XDG_STATE_HOME="$tmp/nodir" check "a log it cannot write does not change the answer" 2 "$r" "git commit -m x" "$reviewed" "did not use the eesti-keel skill"
est 0 "with the skill called it passes" a.ts "x = 'Mängi veel'" "$with_skill"
est 0 "with the skill's file read it passes" a.ts "x = 'Mängi veel'" "$(transcript read-skill "$review" "$(read_row /w/.claude/skills/eesti-keel/SKILL.md)")"
est 0 "Antigravity's read of it passes too" a.ts "x = 'Mängi veel'" "$(transcript anti-skill "$review" "$(anti_row view_file AbsolutePath 'C:\khe\.agents\skills\eesti-keel\SKILL.md')")"
est 2 "the skill named only in text is blocked" a.ts "x = 'Mängi veel'" "$(transcript text-skill "$review" "$(text_row 'eesti-keel/SKILL.md')")"
est 2 "a read of another file is blocked" a.ts "x = 'Mängi veel'" "$(transcript other-read "$review" "$(read_row /w/docs/eesti-keel/README.md)")"
est 2 "two common words are blocked" a.py "x = 'see on siis hea'"
est 0 "two that are English words too pass" a.py "x = 'see what is on'"
est 2 "an et: key is blocked" a.ts "x = { et: 'Kood GitHubis', en: 'Code on GitHub' }"
est 0 "an en: key passes" a.ts "x = { en: 'Code on GitHub' }"
est 2 "a file named et is blocked" locales/et.ts "a: 'Lehe lingid',"
est 0 "a file named en passes" locales/en.ts "a: 'Play with Krästupall',"
est 2 "a page in Estonian is blocked" a.html $'<html lang="et">\n<body>\n<p>Lehe lingid</p>'
est 0 "an English part of it passes" a.html $'<html lang="et">\n<body>\n<p lang="en">Code on GitHub</p>'
est 2 "YAML block text under et: is blocked" a.yaml $'title:\n  et: >-\n    Kood\n    Lehe lingid\n  en: Code'
est 0 "YAML text under en: passes" a.yaml $'title:\n  en: >-\n    Links of the page\n  de: x'
est 2 "a text on its own line there is blocked" a.html $'<html lang="et">\n<p>\n  Lehe lingid\n</p>'
est 0 "an English block of it at column 0 passes" a.html $'<html lang="et">\n  <pre lang="en">\nname: the page\nYou review a plan\n</pre>'
est 2 "and the Estonian after that block is blocked" a.html $'<html lang="et">\n  <pre lang="en">\nYou review a plan\n</pre>\n<p>Lehe lingid</p>'
est 0 "an English part inside a line passes" a.html $'<html lang="et">\n<p>Kood <span lang="en">Code on GitHub</span></p>'
est 2 "a link to an English page is blocked" a.html $'<html lang="et">\n<a href="/x" hreflang="en">Lehe lingid</a>'
est 2 "a list at its et: key's depth is blocked" a.yaml $'title:\n  et:\n  - Lehe lingid\n  en:\n  - x'
est 0 "and the en: list after it passes" a.yaml $'title:\n  et:\n  - Kood\n  en:\n  - Page links'
est 2 "Windows line ends are read" a.ts $'x = {\r\n  et: {\r\n    a: \'Lehe lingid\',\r'
est 2 "see on is blocked" a.ts "x = 'See on liiga pikk'"
est 0 "see on in English passes" a.ts "x = 'What you see on the map'"
est 0 "colours, names in code and English double vowels pass" a.ts $'a = "1px solid #aaaaaa"\nconst extraArgs = parse(input)\nx = "SaaS pricing page"'
est 0 "a comment in .gitignore passes" .gitignore '# Mängi veel'
est 0 "a Jinja comment passes" a.jinja '{# Mängi veel #}'
est 2 "text after a # in a string is blocked" a.py 'y = "Kaart #3: mängi edasi"'
est 2 "a heading in YAML block text is blocked" a.yaml $'content: |\n  ## Täna majas on soe'
est 2 "a /* in a string hides nothing after it" a.ts $'y = "Up /* to"\nz = "Mängi veel"'
est 2 "a <!-- in a string hides nothing after it" a.ts $'const o = s.indexOf("<!--")\nx = "Mängi veel"'
est 2 "a self-closing element's lang ends with it" a.astro $'<Code lang="en" code={x} />\n<p>Järgmine rada</p>'
est 0 "in either language" a.astro $'<Head lang="et" />\n<p>Code on GitHub</p>'
est 2 "a self-closing one inside an English one too" a.html $'<div lang="en">\n<div class="x" />\n</div>\n<p>Järgmine rada</p>'
est 2 "a {# in CSS is no comment" a.html $'<style>@media print{#map{top:0}}</style>\n<p>Mängi veel</p>'
est 0 "en: beside et: in a list item passes" a.yaml $'- et: >-\n    Kood\n  en: Links of the page'
est 0 "a comment after a step's block text passes" a.yaml $'- run: |\n    ls\n  name: x # Mängi veel'
est 0 "a hash and German pass" a.yaml $'checksum: 12aabcf0daab11 aa12bb34\nx: { de: "Öffnen Sie das" }'
est 2 "words around an inline tag are blocked" a.html '<p>Mängi <b>veel</b></p>'
est 2 "a name with an apostrophe is blocked" a.py $'x = "Lallipall\'i mäng"'
est 2 "text before a script on its line is blocked" a.html '<p>Mängi veel</p><script>'
est 2 "text beside <html lang=et> is blocked" a.html '<html lang="et"><body><p>Lehe lingid</p></body></html>'
est 2 "text on its own line in JSX is blocked" a.tsx $'<p>\n  Järgmine rada\n</p>'
est 2 "text escaped in JSON is blocked" a.json '{"a": "M\u00e4ngi veel"}'
est 0 "one word passes" a.ts "x = 'Mängi'"
est 0 "a comment passes" a.ts $'// Mängi veel\n/* Mängi\n   veel kord */\nx = 1 // Mängi veel'
est 0 "a comment in Python passes" a.py $'# Mängi veel\nx = 1  # Mängi veel'
est 0 "English about an Estonian name passes" a.ts "x = 'the page Süsteem and its links'"
est 0 "slugs and paths pass" a.py "x = ['kabi-padja-all', 'tuulik/katse_uus.gcode']"
est 0 "a test passes" tests/a.ts "x = 'Mängi veel'"
est 0 "a test file passes" src/a.test.ts "x = 'Mängi veel'"
est 0 "a lock file passes" Cargo.lock "x = 'Mängi veel'"
est 0 "Markdown passes" docs/a.md "Mängi veel"
repo khe-bunny-tales; mkdir -p "$r/stories"; echo "Mängi veel" > "$r/stories/a.md"
check "a story's untracked Markdown is blocked" 2 "$r" "git add stories/a.md && git commit -m x" "$reviewed" "stories/a.md:1"
rm -r "$r/stories"; mkdir "$r/kids"; echo "Mängi veel" > "$r/kids/a.md"
check "so is one for the children" 2 "$r" "git add kids/a.md && git commit -m x" "$reviewed" "kids/a.md:1"
rm -r "$r/kids"; mkdir "$r/drafts" "$r/stories"; printf 'told: no\nMängi veel\n' > "$r/drafts/a.md"; git -C "$r" add drafts
check "a draft passes" 0 "$r" "git commit -m x" "$reviewed"
git -C "$r" commit -q -m draft; git -C "$r" mv drafts/a.md stories/a.md
check "a draft moved to the stories is blocked" 2 "$r" "git commit -m x" "$reviewed" "stories/a.md:2"
git -C "$r" reset -q --hard; rm -r "$r/drafts"; git -C "$r" add drafts; echo "Mängi veel" > "$r/README.md"; git -C "$r" add README.md
check "its README passes" 0 "$r" "git commit -m x" "$reviewed"
repo khe-makett; mkdir "$r/makett"; echo "Mängi veel" > "$r/makett/a.md"; git -C "$r" add makett
check "khe-makett's makett/ is blocked" 2 "$r" "git commit -m x" "$reviewed" "makett/a.md:1"
repo; echo x > "$r/a.txt"; chmod 000 "$r/a.txt"
check "an untracked file it cannot read is named with the way out" 2 "$r" "git commit -m x" "$reviewed" 'KHE_ESTONIAN_SKIP="<reason>"'
check "and the skip passes it" 0 "$r" 'KHE_ESTONIAN_SKIP="x" git commit -m x' "$reviewed"
chmod 600 "$r/a.txt"
repo; printf 'a = 1\nx = "Mängi veel"\n' > "$r/a.py"; git -C "$r" add a.py; git -C "$r" commit -q -m y
printf 'b = 2\n' >> "$r/a.py"
check "Estonian that was there already passes" 0 "$r" "git commit -m x a.py" "$reviewed"
mkdir "$r/src"; git -C "$r" checkout -q a.py; echo 'a = 1' > "$r/a.py"; echo '    x = "Mängi veel"' > "$r/src/b.py"; git -C "$r" add a.py src/b.py
check "a line that only moved passes" 0 "$r" "git commit -m x" "$reviewed"
repo; echo 'x = "Mängi veel"' > "$r/a.py"; git -C "$r" add a.py; echo 'x = 1' > "$r/a.py"
check "a staged line taken out only on disk is blocked" 2 "$r" "git commit -m x" "$reviewed" "a.py:1"
mv "$ws/.claude/hooks/estonian-lines.awk" "$tmp/lines.awk"
check "without estonian-lines.awk it is blocked with the way out" 2 "$r" "git commit -m x" "$with_skill" 'KHE_ESTONIAN_SKIP="<reason>"'
mv "$tmp/lines.awk" "$ws/.claude/hooks/estonian-lines.awk"

# The queue: one check at a time, and what waits for it.
if command -v flock >/dev/null 2>&1 || command -v lockf >/dev/null 2>&1; then
    for n in slow1 slow2 slow3; do repo "$n"; lines 5 > "$r/a.py"; git -C "$r" add a.py; done
    for n in slow1 slow2 slow3; do
        check "$n commits while others do" 0 "$ws/repos/$n" "git commit -m x" "$reviewed" > "$tmp/$n.out" &
    done
    wait
    cat "$tmp"/slow?.out; fails=$((fails + $(cat "$tmp"/slow?.out | grep -c '^FAIL')))
    if [[ "$(tr '\n' ' ' < "$tmp/turns")" == "in out in out in out " ]]; then echo "ok   checks run one at a time"
    else echo "FAIL checks run one at a time: $(tr '\n' ' ' < "$tmp/turns")"; fails=$((fails + 1)); fi

    # A gate killed in the middle of its check leaves the turn to the next one.
    : > "$tmp/hang"
    jq -n --arg cwd "$ws/repos/slow1" --arg t "$reviewed" '{tool_input: {command: "git commit -m x"}, cwd: $cwd, transcript_path: $t}' > "$tmp/in"
    CLAUDE_PROJECT_DIR="$ws" /bin/bash "$gate" < "$tmp/in" > /dev/null 2>&1 & killed=$!
    until [[ -e "$tmp/hung" ]]; do sleep 0.05; done
    kill -9 "$killed"; wait "$killed" 2>/dev/null
    if (. "$ws/.claude/hooks/nvm-default.sh"; open_turn; take_turn 0); then echo "ok   a killed gate gives its turn back"
    else echo "FAIL a killed gate gives its turn back"; fails=$((fails + 1)); fi
    rm -f "$tmp/hang"

    # Another gate has the turn from here on.
    (. "$ws/.claude/hooks/nvm-default.sh"; open_turn; take_turn 0; : > "$tmp/held"; exec sleep 60) & holder=$!
    until [[ -e "$tmp/held" ]]; do sleep 0.05; done
    took() { # took <name> <most seconds>
        if ((SECONDS <= $2)); then echo "ok   $1"; else echo "FAIL $1: took $SECONDS s"; fails=$((fails + 1)); fi
    }
    export KHE_CHECK_WAIT=20
    SECONDS=0; check "a commit without a review is refused in the queue" 2 "$ws/repos/slow1" "git commit -m x" "$(transcript bare '{}')"
    took "it is refused without the wait" 10
    repo no-check; printf 'x\n' > "$r/a.md"; git -C "$r" add a.md
    SECONDS=0; check "a repo without a check commits past the queue" 0 "$r" "git commit -m x" "$reviewed"
    took "it does not wait" 10
    export KHE_CHECK_WAIT=1; : > "$tmp/turns"
    check "a commit goes on once it has waited long enough" 0 "$ws/repos/slow1" "git commit -m x" "$reviewed"
    if grep -q out "$tmp/turns"; then echo "ok   its check ran"; else echo "FAIL its check did not run"; fails=$((fails + 1)); fi
    unset KHE_CHECK_WAIT
    kill "$holder"; wait "$holder" 2>/dev/null
fi

[[ $fails -eq 0 ]] || { echo "$fails failed"; exit 1; }
echo "all passed"
