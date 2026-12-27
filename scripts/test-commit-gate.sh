#!/usr/bin/env bash
# Tests four rules of the commit gate (.claude/hooks/commit-gate.sh): a commit
# that may add more than 200 code lines needs a reviewed plan named in the
# session, one that may add a file over 10 MB is refused, pii-paths.conf
# excepts a personal-data rule in one folder of one repo, and a code commit
# needs a work card this session started that runs on this machine. Fixture
# repos in a temporary workspace, synthetic transcripts, a made-up gh and uname.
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

[[ $fails -eq 0 ]] || { echo "$fails failed"; exit 1; }
echo "all passed"
