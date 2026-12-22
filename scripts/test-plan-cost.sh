#!/bin/bash
# Fixture test for scripts/plan-cost.sh: synthetic transcripts in a temporary
# folder, no real session text. Every priced row is 50000 output tokens on
# claude-opus-5-5, so each one costs exactly $1.00. Needs jq, perl and git.
# Runs under macOS /bin/bash 3.2 and bash 5: bash scripts/test-plan-cost.sh
set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap '[[ -n "${KEEP:-}" ]] || rm -rf "$work"' EXIT
failures=0
pass() { echo "ok   $1"; }
fail() {
    echo "FAIL $1"
    [[ -z "${2:-}" ]] || echo "     got: $2"
    failures=$((failures + 1))
}
expect_eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "$2"; fi; }

# The plan: committed as old-alpha.md, then renamed to alpha.md in git.
meta="$work/meta"
mkdir -p "$meta/plans"
git -C "$meta" init -q -b main
git -C "$meta" config user.name Test
git -C "$meta" config user.email test@example.com
printf '# Alpha\n' >"$meta/plans/old-alpha.md"
git -C "$meta" add plans/old-alpha.md && git -C "$meta" commit -q -m add
git -C "$meta" mv plans/old-alpha.md plans/alpha.md && git -C "$meta" commit -q -m rename
plan="$meta/plans/alpha.md"

proj="$work/projects/-fixture"
mkdir -p "$proj"
n=0
id() { printf 'msg_%s_%s_%s' "$RANDOM" "$RANDOM" "$RANDOM"; }
dollar='{"output_tokens":50000,"speed":"standard"}'
# a <id> <ts> <content json> [<usage json>] [<model>]
a() {
    jq -n -c --arg id "$1" --arg ts "$2" --argjson c "$3" --argjson u "${4:-$dollar}" \
        --arg m "${5:-claude-opus-5-5}" \
        '{type: "assistant", timestamp: $ts, message: {id: $id, model: $m, content: $c, usage: $u}}'
}
human() { jq -n -c --arg ts "$1" --arg t "$2" '{type: "user", origin: {kind: "human"}, timestamp: $ts, message: {content: $t}}'; }
# A typed prompt with an attachment: its content is an array of blocks.
human_blocks() { jq -n -c --arg ts "$1" --arg t "$2" '{type: "user", origin: {kind: "human"}, timestamp: $ts, message: {content: [{type: "text", text: $t}, {type: "image"}]}}'; }
result() { jq -n -c --arg ts "$1" '{type: "user", timestamp: $ts, message: {content: [{type: "tool_result", tool_use_id: "x", content: "done"}]}}'; }
goal() {
    jq -n -c --arg ts "$1" --arg g "$2" \
        '{type: "user", timestamp: $ts, message: {content: ("<command-name>/goal</command-name>\n<command-args>" + $g + "</command-args>")}}'
}
tool() { jq -n -c --arg n "$1" --arg i "${3:-tu_$RANDOM}" --argjson in "$2" '[{type: "tool_use", id: $i, name: $n, input: $in}]'; }
text() { jq -n -c --arg t "$1" '[{type: "text", text: $t}]'; }
sub() { # sub <session> <agent id> <meta json> <rows...>
    local dir="$proj/$1/subagents" f
    mkdir -p "$dir"
    printf '%s\n' "$3" >"$dir/agent-$2.meta.json"
    f="$dir/agent-$2.jsonl"
    shift 3
    printf '%s\n' "$@" >"$f"
}

# S1 plans (under plan mode's slug, then an uncommitted mv to old-alpha.md)
# and runs the plan.
T=2026-12-01T10:00
s1="$proj/s1.jsonl"
dup="$(id)"
{
    human "$T:00Z" "plan the alpha change"
    a "$(id)" "$T:01Z" "$(tool Write '{"file_path":"/w/repos/khe-meta/plans/slug-a.md","content":"x"}')"
    a "$(id)" "$T:02Z" "$(tool Agent '{"description":"Review the plan"}' t1)"
    a "$(id)" "$T:03Z" "$(tool Bash '{"command":"mv /w/repos/khe-meta/plans/slug-a.md /w/repos/khe-meta/plans/old-alpha.md"}')"
    goal "$T:04Z" "every step in repos/khe-meta/plans/old-alpha.md is checked"
    a "$dup" "$T:05Z" "$(tool Edit '{"file_path":"/w/repos/khe-meta/plans/old-alpha.md"}')"
    a "$dup" "$T:05Z" "$(text 'same message, second block')"
    a "$(id)" "$T:06Z" "$(tool Skill '{"skill":"simplify"}')"
    a "$(id)" "$T:07Z" "$(tool Agent '{"description":"Simplify: reuse"}' t2)"
    result "$T:08Z"
    a "$(id)" "$T:09Z" "$(text 'still simplifying')"
    a "$(id)" "$T:10Z" "$(tool Skill '{"skill":"code-review"}')"
    a "$(id)" "$T:11Z" "$(tool Agent '{"description":"Look at the diff"}' t3)"
    human "$T:12Z" "fine"
    a "$(id)" "$T:13Z" "$(text 'advised')" \
        '{"output_tokens":50000,"speed":"standard","iterations":[{"type":"message","output_tokens":50000},{"type":"advisor_message","model":"claude-opus-5-5","output_tokens":50000}]}'
    a "$(id)" "$T:14Z" "$(tool Agent '{"description":"Opus check of Run 2 vs plan"}' t5)"
    a "$(id)" "$T:15Z" "$(tool Agent '{"description":"Security pass"}' t6)"
    a "$(id)" "$T:16Z" "$(tool Skill '{"skill":"retro"}')"
    a "$(id)" "$T:17Z" "$(text 'retro')"
    a "$(id)" "$T:18Z" "$(text 'fast')" '{"output_tokens":50000,"speed":"fast"}'
    a "$(id)" "$T:19Z" "$(text 'unknown')" '{"output_tokens":50000}' claude-nova-9
    a "$(id)" "$T:20Z" "$(text 'synthetic')" '{"output_tokens":0}' '<synthetic>'
    printf '{"type":"assistant","timestamp":"%s:21Z","message":{"id":"half' "$T"
} >"$s1"
sub s1 r1 '{"agentType":"plan-reviewer","description":"Review the plan","toolUseId":"t1","spawnDepth":1}' \
    "$(a "$(id)" "$T:02Z" "$(text 'review')")"
sub s1 r2 '{"agentType":"general-purpose","description":"Simplify: reuse","toolUseId":"t2","spawnDepth":1}' \
    "$(a "$(id)" "$T:07Z" "$(text 'reuse')")"
sub s1 r3 '{"agentType":"general-purpose","description":"Look at the diff","toolUseId":"t3","spawnDepth":1}' \
    "$(a "$(id)" "$T:11Z" "$(tool Agent '{"description":"deeper"}' t4)")"
sub s1 r4 '{"agentType":"general-purpose","description":"deeper","toolUseId":"t4","spawnDepth":2,"parentAgentId":"r3"}' \
    "$(a "$(id)" "$T:11Z" "$(text 'deeper')")"
sub s1 r5 '{"agentType":"general-purpose","description":"Opus check of Run 2 vs plan","toolUseId":null,"spawnDepth":1}' \
    "$(a "$(id)" "$T:14Z" "$(text 'checked')")"
sub s1 r6 '{"agentType":"general-purpose","description":"Security pass","toolUseId":"t6","spawnDepth":1}' \
    "$(a "$(id)" "$T:15Z" "$(tool Skill '{"skill":"security-review"}')")" \
    "$(a "$(id)" "$T:15Z" "$(text 'reviewed')")"

# S2: a later run of the plan under its present name, with a simplify span
# that a typed prompt closes; nobody plans in it. Its brief comes with an
# attachment.
U=2026-12-10T09:00
{
    human_blocks "$U:00Z" "run the next part of repos/khe-meta/plans/alpha.md"
    a "$(id)" "$U:01Z" "$(tool Skill '{"skill":"simplify"}')"
    a "$(id)" "$U:02Z" "$(text 'simplify')"
    result "$U:03Z"
    a "$(id)" "$U:04Z" "$(text 'simplify')"
    human "$U:05Z" "ok"
    a "$(id)" "$U:06Z" "$(text 'work')"
} >"$proj/s2.jsonl"

# S3 only reads the plan, as next does: it is left out.
{
    human "2026-12-11T08:00:00Z" "what next"
    a "$(id)" "2026-12-11T08:00:01Z" "$(tool Read '{"file_path":"/w/repos/khe-meta/plans/alpha.md"}')"
    a "$(id)" "2026-12-11T08:00:02Z" "$(tool Bash '{"command":"cat /w/repos/khe-meta/plans/alpha.md"}')"
} >"$proj/s3.jsonl"

# S5 edits a file of the plan's name outside plans/ and gets a peer message
# naming the plan: neither is work on it, so it is left out.
{
    human "2026-12-12T08:00:00Z" "fix the runbook"
    a "$(id)" "2026-12-12T08:00:01Z" "$(tool Edit '{"file_path":"/w/repos/khe-homelab/infrastructure/alpha.md"}')"
    jq -n -c '{type: "user", origin: {kind: "peer"}, timestamp: "2026-12-12T08:00:02Z", message: {content: "approved repos/khe-meta/plans/alpha.md"}}'
    a "$(id)" "2026-12-12T08:00:03Z" "$(text 'noted')"
} >"$proj/s5.jsonl"

# S6 writes gamma.md without plan mode or /goal, works on it, runs a retro,
# then a second run after the retro; one row is a dated haiku over 100k.
printf '# Gamma\n' >"$meta/plans/gamma.md"
V=2026-12-15T06
{
    human "$V:00:00Z" "write the gamma plan"
    a "$(id)" "$V:00:01Z" "$(tool Write '{"file_path":"/w/repos/khe-meta/plans/gamma.md","content":"x"}')"
    a "$(id)" "$V:00:02Z" "$(text 'planning')"
    human_blocks "$V:00:03Z" "now do it"
    a "$(id)" "$V:00:04Z" "$(text 'haiku')" '{"input_tokens":200000,"speed":"standard"}' claude-haiku-5-5-20261001
    a "$(id)" "$V:00:05Z" "$(text 'work')"
    a "$(id)" "$V:10:00Z" "$(tool Skill '{"skill":"retro"}')"
    a "$(id)" "$V:10:01Z" "$(text 'retro')"
    human "$V:20:00Z" "next run"
    a "$(id)" "$V:21:00Z" "$(text 'work again')"
    a "$(id)" "$V:22:00Z" "$(tool Edit '{"file_path":"/w/repos/khe-meta/plans/gamma.md"}')"
} >"$proj/s6.jsonl"

# S7 runs another plan first, then writes delta.md in plan mode. A
# compaction summary and a goal check-in are no prompts; a typed /simplify
# opens its span and a commit closes it. S8 is a fork of S7: the rows it
# copied count once.
printf '# Delta\n' >"$meta/plans/delta.md"
W=2026-12-16T07
{
    goal "$W:00:00Z" "run repos/khe-meta/plans/epsilon.md"
    human "$W:00:01Z" "write the delta plan"
    a "$(id)" "$W:00:02Z" "$(tool Write '{"file_path":"/w/repos/khe-meta/plans/delta.md","content":"x"}')"
    a "$(id)" "$W:00:03Z" "$(tool ExitPlanMode '{}')"
    jq -n -c --arg ts "$W:00:04Z" '{type: "user", isCompactSummary: true, timestamp: $ts, message: {content: "This session is being continued"}}'
    a "$(id)" "$W:00:05Z" "$(text 'still planning')"
    jq -n -c --arg ts "$W:00:06Z" '{type: "user", origin: {kind: "human"}, timestamp: $ts, message: {content: "<command-name>/simplify</command-name>\n<command-message>simplify</command-message>"}}'
    a "$(id)" "$W:00:07Z" "$(text 'simplify')"
    a "$(id)" "$W:00:08Z" "$(tool Bash '{"command":"git -C /w commit -m x"}')"
    a "$(id)" "$W:00:09Z" "$(text 'next step')"
    a "$(id)" "$W:00:10Z" "$(tool Skill '{"skill":"code-review"}')"
    a "$(id)" "$W:00:11Z" "$(text 'review')"
    jq -n -c --arg ts "$W:00:12Z" '{type: "user", isMeta: true, timestamp: $ts, message: {content: "Goal check-in: not yet"}}'
    a "$(id)" "$W:00:13Z" "$(text 'review')"
} >"$proj/s7.jsonl"
{
    cat "$proj/s7.jsonl"
    human "$W:29:00Z" "go on"
    a "$(id)" "$W:30:00Z" "$(text 'fork work')"
} >"$proj/s8.jsonl"
expect_eq "a goal of another plan, compaction, typed /simplify, commit, check-in, fork" \
    "$(bash "$here/plan-cost.sh" "$meta/plans/delta.md" --projects "$proj" 2>&1)" \
    '**Cost:** plan $3.00; work $3.00; plan review -; plan check -; simplify $2.00; code review $2.00; security review -; retro -; other -; total $10.00; sessions 2+0; unpriced 0.'

# S9 only meets the plan's name in a tool's output: left out, no error.
jq -n -c '{type: "user", timestamp: "2026-12-17T08:00:00Z", message: {content: [{type: "tool_result", tool_use_id: "x", content: "plans/alpha.md"}]}}' >"$proj/s9.jsonl"

run() { bash "$here/plan-cost.sh" "$plan" --projects "$proj" "$@" 2>&1; }
gamma() { bash "$here/plan-cost.sh" "$meta/plans/gamma.md" --projects "$proj" "$@" 2>&1; }
expect_eq "planned without plan mode or /goal, a dated haiku over 100k" "$(gamma)" \
    '**Cost:** plan $2.00; work $4.10; plan review -; plan check -; simplify -; code review -; security review -; retro $1.00; other -; total $7.10; sessions 1+0; unpriced 0.'
expect_eq "--since keeps a later run of the same session, from then on" "$(gamma --since "$V:15:00Z")" \
    '**Cost:** plan $0.00; work $2.00; plan review -; plan check -; simplify -; code review -; security review -; retro -; other -; total $2.00; sessions 1+0; unpriced 0.'


expect_eq "all runs" "$(run)" \
    '**Cost:** plan $3.00; work $9.00; plan review $1.00; plan check $1.00; simplify $6.00; code review $3.00; security review $2.00; retro $1.00; other -; total $26.00; sessions 1+1; unpriced 2.'
expect_eq "--since leaves the earlier run out, and no session planned" "$(run --since 2026-12-05T00:00:00+02:00)" \
    '**Cost:** plan -; work $2.00; plan review -; plan check -; simplify $2.00; code review -; security review -; retro -; other -; total $4.00; sessions 0+1; unpriced 0.'
expect_eq "--since after every run" "$(run --since 2026-12-12)" \
    '**Cost:** plan -; work -; plan review -; plan check -; simplify -; code review -; security review -; retro -; other -; total $0.00; sessions 0+0; unpriced 0.'

printf '# Beta\n' >"$meta/plans/beta.md"
expect_eq "two plans in one run" "$(bash "$here/plan-cost.sh" "$plan" "$meta/plans/beta.md" --projects "$proj" --since 2026-12-05 2>&1)" \
    "$(printf '%s\t%s\n%s\t%s' alpha.md \
        '**Cost:** plan -; work $2.00; plan review -; plan check -; simplify $2.00; code review -; security review -; retro -; other -; total $4.00; sessions 0+1; unpriced 0.' \
        beta.md \
        '**Cost:** plan -; work -; plan review -; plan check -; simplify -; code review -; security review -; retro -; other -; total $0.00; sessions 0+0; unpriced 0.')"

# A name beyond ASCII, a prompt ending in the path and a full stop, and a
# folder that is not there.
printf '# K\n' >"$meta/plans/küte.md"
{
    human "2026-12-18T08:00:00Z" "run plans/küte.md."
    a "$(id)" "2026-12-18T08:00:01Z" "$(text work)"
} >"$proj/s10.jsonl"
expect_eq "a non-ASCII name, a full stop after it, a missing folder" \
    "$(bash "$here/plan-cost.sh" "$meta/plans/küte.md" --projects "$proj" --projects "$work/none" 2>/dev/null)" \
    '**Cost:** plan -; work $1.00; plan review -; plan check -; simplify -; code review -; security review -; retro -; other -; total $1.00; sessions 0+1; unpriced 0.'
printf '# Zeta\n' >"$meta/plans/zeta.md"
{
    human "2026-12-19T08:00:00Z" "run plans/zeta.md"
    a "$(id)" "2026-12-19T08:00:01Z" "$(text work)" "$dollar" claude-opus-5-6
    a "$(id)" "2026-12-19T08:00:02Z" "$(text work)" "$dollar" claude-opus-5-99
} >"$proj/s11.jsonl"
expect_eq "Opus 5.6 has its own price, a version with no row is unpriced" \
    "$(bash "$here/plan-cost.sh" "$meta/plans/zeta.md" --projects "$proj" 2>&1)" \
    '**Cost:** plan -; work $1.00; plan review -; plan check -; simplify -; code review -; security review -; retro -; other -; total $1.00; sessions 0+1; unpriced 1.'
expect_eq "no project folders" "$(HOME="$work" bash "$here/plan-cost.sh" "$plan" 2>&1)" \
    '**Cost:** plan -; work -; plan review -; plan check -; simplify -; code review -; security review -; retro -; other -; total $0.00; sessions 0+0; unpriced 0.'

# --verify: rows before the last cost-state row, subagents by timestamp.
v="$work/verify.jsonl"
{
    a "$(id)" "$T:01Z" "$(text one)"
    a "$(id)" "$T:02Z" "$(text two)"
    a "$(id)" "$T:02Z" "$(text three)" "$dollar" claude-opus-5-99
    jq -n -c '{type: "cost-state", modelUsage: {"claude-opus-5-5": {costUSD: 1}}}'
    jq -n -c '{type: "cost-state", modelUsage: {"claude-opus-5-5": {costUSD: 3}}}'
    a "$(id)" "$T:09Z" "$(text after)"
} >"$v"
mkdir -p "$work/verify/subagents"
{
    a "$(id)" "$T:02Z" "$(text inside)"
    a "$(id)" "$T:05Z" "$(text later)"
} >"$work/verify/subagents/agent-v1.jsonl"
expect_eq "--verify" "$(bash "$here/plan-cost.sh" --verify "$v" 2>&1)" \
    "$(printf 'claude-opus-5-5\tscript 3\tharness 3\tdiff 0%%\nclaude-opus-5-99\tscript 0\tharness 0\tdiff -\tunpriced 1')"

[[ "$failures" -eq 0 ]] || { echo "$failures failed"; exit 1; }
echo "all passed"
