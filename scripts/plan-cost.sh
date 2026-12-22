#!/usr/bin/env bash
# What the sessions that worked on a plan cost, in API-equivalent US dollars,
# read from this machine's Claude Code transcripts.
#
#   scripts/plan-cost.sh <plan file>... [--since <ISO time>] [--projects <dir>]...
#   scripts/plan-cost.sh --verify <session.jsonl>
#
# Prints the **Cost:** line the retro skill copies under a plan's Caught line:
#   **Cost:** plan $a; work $b; plan review $c; plan check $d; simplify $e;
#   code review $f; security review $g; retro $h; other $i; total $t;
#   sessions <p>+<r>; unpriced <u>.
# `-` marks a bucket no session filled, and plan only when no session wrote
# the plan; <p> counts the sessions that wrote the plan file, <r> the others;
# <u> the assistant rows left unpriced (fast mode, an unknown model). Given several plan files it reads the transcripts
# once and prints `<file name><TAB><line>` per plan.
#
# Sessions: the main transcripts under each --projects directory (default:
# the project directories of ~/.claude and ~/.claude-isiklik whose key starts
# with the workspace root's) that worked on the plan under its file name or
# an earlier one (from `git log --follow` in khe-meta and from `mv` or `git
# mv` calls into the name in the sessions found): a Write or Edit of it, a
# Bash call that stages, commits or moves it, or a prompt or brief naming it.
# A session that only reads it, or names it only in a file of the same name
# outside plans/, does not count. With --since, a session counts when such
# an event is at or after it, and only its rows from then on.
#
# Buckets: in the main loop a Skill call to simplify, code-review,
# security-review or retro, or the operator typing one, opens a span that the
# next such call, the next row a person typed or a git commit closes; the
# rest is work, except that in a session that wrote the plan file the rows
# before its first /goal that names the plan or follows its first write (when
# there is none, before the first prompt after its last ExitPlanMode or else
# after that first write) are plan. A row a fork copied counts once. A
# subagent goes by a Skill call in its own transcript, then by its parent
# subagent, then by the span its spawning call sits in, then by its type or
# description (plan check, plan review), else other. An advisor call, an
# iteration of a row, is priced by its own model into the row's bucket. A
# session that worked on several plans counts in full for each. One that
# wrote the plan only through a script in Bash, not Write or Edit, is not
# seen as its writer, so its planning reads as work.
#
# --verify prints, per model, this script's sum of a session's rows before
# its last cost-state row beside the harness's costUSD there. The harness
# also counts calls with no row (compaction, WebFetch's haiku, titles), so
# the script reads a little low.
#
# Prices: USD per million tokens from
# https://platform.claude.com/docs/en/about-claude/pricing, read 2026-12-22.
# Runs under macOS /bin/bash 3.2 and bash 5; needs jq and perl. Read-only.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
for tool in jq perl; do
    command -v "$tool" >/dev/null || { echo "plan-cost: $tool is required" >&2; exit 2; }
done
usage() {
    echo "usage: $0 <plan file>... [--since <ISO time>] [--projects <dir>]... | --verify <session.jsonl>" >&2
    exit 2
}

# model, input, 5m write, 1h write, cache read, output. A dated id
# (claude-haiku-4-5-20251001) finds its row; a version with no row is
# unpriced, never priced as the version before it.
# Haiku 5.5's second row applies to a request whose prompt is over 100k.
prices='[
  ["claude-fable-5-2", 8, 10, 16, 0.20, 40],
  ["claude-mythos-5-2", 8, 10, 16, 0.20, 40],
  ["claude-fable-5-1", 10, 12.5, 20, 0.25, 50],
  ["claude-mythos-5-1", 10, 12.5, 20, 0.25, 50],
  ["claude-fable-5", 10, 12.5, 20, 1, 50],
  ["claude-mythos-5", 10, 12.5, 20, 1, 50],
  ["claude-opus-5-6", 4, 5, 8, 0.20, 20],
  ["claude-opus-5-5", 4, 5, 8, 0.20, 20],
  ["claude-opus-5", 5, 6.25, 10, 0.50, 25],
  ["claude-opus-4-8", 5, 6.25, 10, 0.50, 25],
  ["claude-opus-4-7", 5, 6.25, 10, 0.50, 25],
  ["claude-opus-4-6", 5, 6.25, 10, 0.50, 25],
  ["claude-opus-4-5", 5, 6.25, 10, 0.50, 25],
  ["claude-opus-4-1", 15, 18.75, 30, 1.50, 75],
  ["claude-opus-4", 15, 18.75, 30, 1.50, 75],
  ["claude-sonnet-5-6", 2, 2.5, 4, 0.10, 10],
  ["claude-sonnet-5-5", 2, 2.5, 4, 0.10, 10],
  ["claude-sonnet-5", 2, 2.5, 4, 0.20, 10],
  ["claude-sonnet-4-6", 3, 3.75, 6, 0.30, 15],
  ["claude-sonnet-4-5", 3, 3.75, 6, 0.30, 15],
  ["claude-sonnet-4", 3, 3.75, 6, 0.30, 15],
  ["claude-haiku-5-5", 0.10, 0.125, 0.20, 0.01, 0.50],
  ["claude-haiku-5-5>100k", 0.50, 0.625, 1, 0.05, 2.50],
  ["claude-haiku-4-5", 1, 1.25, 2, 0.10, 5]
]'
# Web search, per request; a us-only inference_geo costs 1.1 times.
search_price=0.01

# Shared jq. Rows are {f, line, o}: the file, a line number across all the
# files read, the parsed row, read from feed below; a half-written last line
# parses to nothing.
jq_lib='
def rows: [foreach inputs as $l ({f: null, n: -1};
    if $l | startswith("\u0001") then .f = $l[1:] | .row = false else .n += 1 | .row = true | .l = $l end;
    select(.row) | {f, line: .n, o: (.l | fromjson? | objects)}) | select(.o != null)];
def price($u; $m):
  ($u.cache_creation // {}) as $cc
  | ($u.input_tokens // 0) as $in | ($u.output_tokens // 0) as $out
  | ($u.cache_read_input_tokens // 0) as $cr
  | ($cc.ephemeral_1h_input_tokens // 0) as $w1
  | (if $cc.ephemeral_5m_input_tokens != null then $cc.ephemeral_5m_input_tokens
     else ($u.cache_creation_input_tokens // 0) - $w1 end) as $w5
  | ($m | sub("-[0-9]{8}$"; "")
     | if . == "claude-haiku-5-5" and ($in + $cr + $w5 + $w1) > 100000 then . + ">100k" else . end) as $key
  | ($prices | map(select(.[0] == $key)) | first) as $p
  | if $p == null or (($u.speed // "standard") != "standard") then null
    else (($in * $p[1] + $w5 * $p[2] + $w1 * $p[3] + $cr * $p[4] + $out * $p[5]) / 1e6
          + (($u.server_tool_use.web_search_requests // 0) * $search))
         * (if $u.inference_geo == "us" then 1.1 else 1 end)
    end;
def usage_sum($u):
  ($u.input_tokens // 0) + ($u.output_tokens // 0) + ($u.cache_read_input_tokens // 0)
  + ($u.cache_creation_input_tokens // 0);
# Assistant rows worth pricing, the first of each message.id per file. An
# advisor call is an iteration of the row, priced by its own model.
def assistant_rows:
  map(select(.o.type == "assistant" and (.o.message | objects | .model) != "<synthetic>"
             and ((.o.message.usage // null) | objects | usage_sum(.) > 0)))
  | unique_by([.f, (.o.message.id // ("line" + (.line | tostring)))]) | sort_by(.line)
  | map({f, line, ts: .o.timestamp, id: .o.message.id,
         parts: ([{model: .o.message.model, cost: price(.o.message.usage; .o.message.model)}]
           + [.o.message.usage.iterations // [] | .[] | objects | select(.type == "advisor_message")
              | (.model // "unknown") as $am | {model: $am, cost: price(.; $am)}])});
def tool_uses: select(.type == "assistant") | .message | objects | .content | arrays | .[] | objects
  | select(.type == "tool_use");
def skill_bucket: {"simplify": "simplify", "code-review": "code review",
  "security-review": "security review", "retro": "retro"}[.];
# The bucket of each Skill call in a row, null for any other skill.
def skills: [tool_uses | select(.name == "Skill") | .input.skill // "" | strings | sub("^.*:"; "") | skill_bucket]
  | map(select(. != null));
# A plan is named by its path under plans/, so a file of the same name
# elsewhere is not it.
def word_re($n): "(^|[^A-Za-z0-9._-])plans/" + ($n | gsub("[.]"; "[.]")) + "($|[^A-Za-z0-9._-]|[.]($|[^A-Za-z0-9_-]))";
def any_name($s): any($names[]; . as $n | $s | test(word_re($n)));
def plan_write: tool_uses | select((.name == "Write" or .name == "Edit" or .name == "MultiEdit")
  and ((.input.file_path // "") | strings | . as $p | any($names[]; . as $n | $p | endswith("/plans/" + $n) or $p == "plans/" + $n)));
# A row a person or the harness gave the session as its task: a typed
# prompt, a slash command such as /goal, a session'"'"'s opening brief. Not a
# tool result, a peer message, a notification, a compaction summary or a row
# the harness marks as meta (a hook'"'"'s note, a goal check-in).
def prompt: .type == "user" and .isMeta != true and .isCompactSummary != true
  and (((.origin | objects | .kind) // null) as $k
  | $k == "human" or ($k == null and (.message | objects | .content | type) == "string"
    and (.message.content | test("^[[:space:]]*<(task-notification|cross-session|system-reminder|local-command-)") | not)));
def goal: prompt and ((.message.content | strings
  | test("<command-name>/goal</command-name>") and (test("<command-args>[[:space:]]*clear[[:space:]]*</command-args>") | not)) // false);
# The bucket of a review command the operator typed, such as /simplify.
def typed_skill: [select(prompt) | .message.content | strings
  | capture("^[[:space:]]*<command-name>/(?<n>[^<]+)</command-name>")? | .n | sub("^.*:"; "") | skill_bucket]
  | map(select(. != null)) | first;
def epoch: if . == null then null else
  sub("\\.[0-9]+"; "")
  | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then . + "T00:00:00Z" else . end
  | if test("Z$") then fromdateiso8601
    else capture("^(?<d>.*)(?<s>[+-])(?<h>[0-9]{2}):?(?<m>[0-9]{2})$") as $c
      | ($c.d + "Z" | fromdateiso8601)
        - (if $c.s == "+" then 1 else -1 end) * (($c.h | tonumber) * 3600 + ($c.m | tonumber) * 60)
    end end;
'
# jq with the shared definitions' inputs; $names defaults to none.
jql() { jq --argjson prices "$prices" --argjson search "$search_price" --argjson names "${nj:-[]}" "$@"; }

# Prints each file named, after a \001<name> line and ended by a newline: a
# last line still being written has none, and jq -R would join it to the
# next file's first line.
feed() { local f; for f; do printf '\001%s\n' "$f"; cat -- "$f"; echo; done; }

# A session's files: its main transcript, then its subagents'.
session_files() {
    local f
    printf '%s\n' "$1"
    for f in "${1%.jsonl}"/subagents/agent-*.jsonl; do [[ -f "$f" ]] && printf '%s\n' "$f"; done
}

if [[ "${1:-}" == --verify ]]; then
    session="${2:?--verify needs a session transcript}"
    [[ -f "$session" ]] || { echo "plan-cost: no file $session" >&2; exit 2; }
    files=()
    while IFS= read -r f; do files+=("$f"); done < <(session_files "$session")
    feed "${files[@]}" | jql -R -n -r --arg main "$session" "$jq_lib"'
        rows as $all
        | ($all | map(select(.f == $main))) as $mine
        | ($mine | map(select(.o.type == "cost-state")) | last) as $cs
        | if $cs == null then "no cost-state row" | halt_error(1) else . end
        # The last timestamp before the cost-state row bounds the subagents.
        | ($mine | map(select(.line < $cs.line and .o.timestamp != null)) | last | .o.timestamp) as $until
        | ($all | assistant_rows
           | map(select(if .f == $main then .line < $cs.line else .ts != null and .ts <= $until end))
           | map(.parts[])) as $parts
        | ($parts | map(.model) | unique)[]
        | . as $m
        | ($parts | map(select(.model == $m) | .cost)) as $costs
        | ($costs | map(. // 0) | add) as $sum
        | ($costs | map(select(. == null)) | length) as $unpriced
        | ($cs.o.modelUsage[$m].costUSD // 0) as $theirs
        | "\($m)\tscript \($sum * 100 | round / 100)\tharness \($theirs * 100 | round / 100)\t"
          + (if $theirs > 0 then "diff \((($sum - $theirs) / $theirs * 1000 | round) / 10)%" else "diff -" end)
          + (if $unpriced > 0 then "\tunpriced \($unpriced)" else "" end)
    '
    exit $?
fi

plans=() since="" projects=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --since) since="${2:?--since needs an ISO time}"; shift 2 ;;
        --projects) projects+=("${2:?--projects needs a directory}"); shift 2 ;;
        -*) usage ;;
        *) plans+=("$1"); shift ;;
    esac
done
[[ ${#plans[@]} -gt 0 ]] || usage

if [[ ${#projects[@]} -eq 0 ]]; then
    key="$(printf '%s' "$root" | sed 's/[^A-Za-z0-9]/-/g')"
    for base in "$HOME/.claude/projects" "$HOME/.claude-isiklik/projects"; do
        for d in "$base/$key"*; do
            [[ -d "$d" ]] && projects+=("$d")
        done
    done
fi
since_epoch=""
if [[ -n "$since" ]]; then
    since_epoch="$(jql -n -r --arg s "$since" "$jq_lib"' $s | epoch')" && [[ -n "$since_epoch" ]] ||
        { echo "plan-cost: cannot read --since $since" >&2; exit 2; }
fi

tmp="$(mktemp -d)" || exit 1
trap 'rm -r -f -- "$tmp"' EXIT

has_name() { [[ $'\n'"$1"$'\n' == *$'\n'"$2"$'\n'* ]]; }

# One pass over every transcript: writes `main<TAB>name<TAB>extract` to the
# index for each .md file name in it, and to the extract of its session the
# lines session_facts can use, tool calls and prompts naming an .md file, with
# M (main transcript) or S (subagent) before each. A subagent's file stands
# for its session's main transcript.
mkdir "$tmp/x" || exit 1
index_transcripts() {
    : > "$tmp/index"
    [[ ${#projects[@]} -gt 0 ]] || return 0
    # A folder that cannot be read, or goes while find walks, is left out.
    { find -H "${projects[@]}" -name '*.jsonl' -type f || true; } | sort | LC_ALL=C perl -e '
        my $dir = shift; my %want = map { s{/+$}{}r => 1 } @ARGV; my (%num, $n);
        while (my $f = <STDIN>) {
            chomp $f;
            (my $main = $f) =~ s{/subagents/.*}{.jsonl};
            my ($parent) = $main =~ m{^(.*)/};
            $parent =~ s{/+$}{};
            next unless $want{$parent};
            my $x = "$dir/" . ($num{$main} //= ++$n);
            my $kind = $main eq $f ? "M" : "S"; my %seen;
            open(my $in, "<", $f) or next;
            open(my $out, ">>", $x) or die "plan-cost: $x: $!\n";
            while (my $l = <$in>) {
                next if index($l, ".md") < 0;
                $seen{$1} = 1 while $l =~ /(?:\\[nrt])?([A-Za-z0-9._\x80-\xff-]+\.md)/g;
                chomp $l;
                print $out "$kind$l\n" if index($l, "\"type\":\"tool_use\"") >= 0
                    || ($kind eq "M" && index($l, "\"type\":\"user\"") >= 0 && index($l, "\"tool_result\"") < 0);
            }
            close $out or die "plan-cost: $x: $!\n";
            print "$main\t$_\t$x\n" for keys %seen;
        }' "$tmp/x" "${projects[@]}" | sort -u > "$tmp/index"
}

# Names each plan had: its own and the ones git followed it through.
plan_names=()
for plan in "${plans[@]}"; do
    name="${plan##*/}" names="$name"
    [[ "$name" == *.md && -z "$(printf '%s' "$name" | LC_ALL=C tr -d 'A-Za-z0-9._\200-\377-')" ]] ||
        { echo "plan-cost: $name is no plan file name it can look up" >&2; exit 2; }
    plan_dir="$(cd "$(dirname "$plan")" 2>/dev/null && pwd -P)"
    if [[ -n "$plan_dir" ]] && git -C "$plan_dir" rev-parse -q --git-dir >/dev/null 2>&1; then
        while IFS= read -r n; do
            n="${n##*/}"
            [[ -n "$n" ]] && ! has_name "$names" "$n" && names="$names"$'\n'"$n"
        done < <(git -C "$plan_dir" log --follow --name-only --format= -- "$name" 2>/dev/null)
    fi
    plan_names+=("$names")
done
index_transcripts || { echo "plan-cost: could not index the transcripts" >&2; exit 1; }

# Prints <first epoch or ->\t<last epoch>\t<wrote 0|1>\t<renamed-from names>
# for the session whose extract is $1, given the names in $nj. Only the
# lines that hold a name are read: every fact below needs one, and a session
# may hold none in its extract. A user row counts only in the main
# transcript, where it is a prompt or the session's brief; in a subagent's
# file it is the parent's instruction.
session_facts() {
    { LC_ALL=C grep -F -f "$tmp/pat" -- "$1" || [[ $? -eq 1 ]]; } |
        jql -R -n -r "$jq_lib"'
        [inputs | {main: startswith("M"), o: (.[1:] | fromjson? | objects)} | select(.o != null)] as $rows
        | [$rows[] | .o as $row | $row | tool_uses | {ts: $row.timestamp, t: .}] as $calls
        | [$rows[] | .o as $row | $row | plan_write | {ts: $row.timestamp}] as $writes
        | ($writes
           + ($calls | map(select(.t.name == "Bash" and ((.t.input.command // "") | strings
               | any_name(.) and test("(^|[^A-Za-z0-9_-])(git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?(add|commit|mv)|mv)[[:space:]]")))))
           + [$rows[] | select(.main) | .o | select(prompt and any_name(.message.content | if type == "string" then . else [.. | strings] | join(" ") end)) | {ts: .timestamp}]
          | map(.ts | epoch) | map(select(. != null))) as $events
        # mv or git mv <old> <new>, where new is a known name.
        | [$calls[] | select(.t.name == "Bash") | (.t.input.command // "") | strings
            | scan("(?:^|[;&|[:space:]])(?:git[[:space:]]+(?:-C[[:space:]]+[^[:space:]]+[[:space:]]+)?)?mv[[:space:]]+(?:-[A-Za-z]+[[:space:]]+)*(?:--[[:space:]]+)?([^[:space:];&|]+)[[:space:]]+([^[:space:];&|]+)")
            | {old: (.[0] | gsub("[\"\\x27]"; "") | split("/") | last),
               new: (.[1] | gsub("[\"\\x27]"; "") | split("/") | last)}
            | select(.new as $n | $names | index($n)) | .old
            | select(endswith(".md"))] as $olds
        | "\($events | min // "-")\t\($events | max // "-")\t\(if ($writes | length > 0) or ($olds | length > 0) then 1 else 0 end)\t\($olds | unique | join(","))"
    '
}

# Prints a digest of session $1 that needs no plan name, so it is read
# once however many plans share it: per main row its line, time, whether it
# is a prompt, a /goal or an ExitPlanMode, the files it writes, its last
# skill bucket and its tool ids; the priced main rows; per subagent its
# meta, skill bucket and priced rows.
digest_session() {
    local cache files=() metas
    cache="$tmp/d.$(printf '%s' "$1" | cksum | tr ' ' _)"
    [[ -f "$cache" ]] && { printf '%s\n' "$cache"; return; }
    while IFS= read -r f; do files+=("$f"); done < <(session_files "$1")
    metas="$tmp/metas.json"
    for f in "${files[@]:1}"; do
        jq -c --arg f "$f" '{f: $f, m: .}' "${f%.jsonl}.meta.json" 2>/dev/null || jq -n -c --arg f "$f" '{f: $f, m: {}}'
    done > "$metas"
    feed "${files[@]}" | jql -R -n -c --arg main "$1" --slurpfile metas "$metas" "$jq_lib"'
        rows as $rows
        | ($rows | map(select(.f == $main))) as $all
        | {main: [$all[] | .o as $o | [$o | tool_uses] as $t
             | {line, ts: $o.timestamp, p: ($o | prompt),
                g: (if $o | goal then $o.message.content else null end),
                x: ($t | any(.name == "ExitPlanMode")),
                c: ($t | any(.name == "Bash" and ((.input.command // "") | strings
                     | test("(^|[^A-Za-z0-9_-])git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?commit([[:space:]]|$)")))),
                w: [$t[] | select(.name == "Write" or .name == "Edit" or .name == "MultiEdit")
                    | .input.file_path // "" | strings],
                s: (($o | skills | last) // ($o | typed_skill)), t: [$t[] | .id // empty]}
             | select(.p or .s != null or (.t | length > 0) or .x or .c)],
           priced: ($all | assistant_rows | map({id, line, ts, parts})),
           subs: ($rows | map(select(.f != $main)) | group_by(.f)
             | map(.[0].f as $f
                   | {key: ($f | split("/") | last | ltrimstr("agent-") | rtrimstr(".jsonl")),
                      value: {meta: (($metas | map(select(.f == $f)) | first | .m) // {}),
                              skill: ([.[] | .o | skills[]] | first),
                              rows: (assistant_rows | map({id, ts, parts}))}})
             | from_entries)}
    ' > "$cache" || { rm -f "$cache"; return 1; }
    printf '%s\n' "$cache"
}

# Buckets session $1 (wrote the plan: $2) from --since on, given the names
# in $nj, and prints {planned, rows: [{id, b, parts}]}: the rows, not their
# sums, so a row a fork copied into another session counts once.
bucket_session() {
    local d
    d="$(digest_session "$1")" || return 1
    jql -c --argjson wrote "$2" --argjson since "${since_epoch:-null}" "$jq_lib"'
        def kept: $since == null or ((.ts | epoch) // 0) >= $since;
        def writes_plan: .w | any(. as $p | any($names[]; . as $n | $p | endswith("/plans/" + $n) or $p == "plans/" + $n));
        .main as $all | .subs as $subs
        # Where planning ends in a session that wrote the plan: its first
        # /goal that names the plan or comes after its first write of it,
        # else the first prompt after its last ExitPlanMode, else the first
        # prompt after that first write.
        | def prompt_after($x): if $x == null then null
            else $all | map(select(.line > $x and .p)) | first | .line end;
        ($all | map(select(writes_plan)) | first | .line) as $first_write
        | (if $wrote == 1 then
             (($all | map(select(.g != null and (any_name(.g) or ($first_write != null and .line > $first_write))))
               | first | .line)
              // prompt_after($all | map(select(.x)) | last | .line)
              // prompt_after($first_write)
              // -1)
           else -1 end) as $plan_end
        | def phase($l): if $l < $plan_end then "plan" else "work" end;
        # Walk the rows that open or close a span or spawn, in order: a
        # prompt or a git commit closes a span, since a review comes before
        # its commit and a /goal run types no prompt between steps. A spawn
        # call sits in whatever span its row belongs to.
        (reduce $all[] as $r ({span: null, marks: [], tool: {}};
             (if $r.p then .span = null else . end)
             | .span as $pre | (.span // phase($r.line)) as $b
             | (if $r.s != null then .span = $r.s elif $r.c then .span = null else . end)
             | .marks += [[$r.line, $pre, .span]]
             | reduce $r.t[] as $tid (.; .tool[$tid] = $b))) as $walk
        # The span at line $l: that of the last mark at or before it, as it
        # stood at the row of the mark itself or after it.
        | def span_at($l): (-2 - ($walk.marks | bsearch([$l, {}]))) as $j
            | if $j < 0 then null elif $walk.marks[$j][0] == $l then $walk.marks[$j][1] else $walk.marks[$j][2] end;
        def sub_bucket($a; $depth):
            if $a.skill != null then $a.skill
            elif ($a.meta.parentAgentId // null) != null and $subs[$a.meta.parentAgentId] != null and $depth < 8
              then sub_bucket($subs[$a.meta.parentAgentId]; $depth + 1)
            elif ($walk.tool[$a.meta.toolUseId // ""] // "work") as $b | $b != "work" and $b != "plan"
              then $walk.tool[$a.meta.toolUseId]
            else
              ($a.meta.agentType // "") as $t | (($a.meta.description // "") | ascii_downcase) as $d
              | if $t == "plan-checker" or ($d | test("(check|compar)[a-z]* .*(plan|run|diff)|(diff|run) (vs|against|to) (the )?plan|vs plan|against (the )?plan")) then "plan check"
                elif $t == "plan-reviewer" or ($d | test("review[a-z]* .*plan|plan review")) then "plan review"
                elif $t == "code-reviewer" then "code review"
                elif $t == "security-reviewer" then "security review"
                else "other" end
            end;
        {planned: $wrote,
         rows: ([.priced[] | select(kept) | (span_at(.line) // phase(.line)) as $b | {id, b: $b, parts}]
                + [$subs[] | sub_bucket(.; 0) as $b | .rows[] | select(kept) | {id, b: $b, parts}])}
    ' "$d"
}

i=0
for plan in "${plans[@]}"; do
    names="${plan_names[$i]}"
    i=$((i + 1))
    # The sessions that worked on the plan, and names they renamed into one
    # of its names, which are then looked up too, until none is new.
    found=""
    while :; do
        nj="$(printf '%s\n' "$names" | jq -R -n -c '[inputs | select(length > 0)]')"
        printf '%s\n' "$names" > "$tmp/pat"
        found="" new=""
        while IFS=$'\t' read -r f x; do
            facts="$(session_facts "$x")" && [[ -n "$facts" ]] ||
                { echo "plan-cost: could not read $f" >&2; exit 1; }
            IFS=$'\t' read -r first last wrote olds <<<"$facts"
            [[ "$first" == - ]] && continue
            found="$found$f"$'\t'"$last"$'\t'"$wrote"$'\n'
            IFS=',' read -r -a olda <<<"$olds"
            for n in ${olda[@]+"${olda[@]}"}; do
                [[ -n "$n" ]] && ! has_name "$names" "$n" && { names="$names"$'\n'"$n"; new=1; }
            done
        done < <(awk -F'\t' 'NR == FNR { want[$0] = 1; next } want[$2] { print $1 "\t" $3 }' "$tmp/pat" "$tmp/index" | sort -u)
        [[ -z "$new" ]] && break
    done

    sums="$(while IFS=$'\t' read -r f last wrote; do
        [[ -n "$f" ]] || continue
        [[ -n "$since_epoch" && "$last" -lt "$since_epoch" ]] && continue
        bucket_session "$f" "$wrote" || { echo "plan-cost: could not read $f" >&2; exit 1; }
    done <<<"$found")" || exit 1

    line="$(jq -n -r '
        def usd: if . == null then "-" else "$" + ((. * 100 | round) / 100 | tostring
            | if test("\\.") then (if test("\\.[0-9]$") then . + "0" else . end) else . + ".00" end) end;
        [inputs] as $s
        | ([$s[].rows[]] | (map(select(.id == null)) + (map(select(.id != null)) | unique_by(.id)))) as $rows
        | (reduce ($rows[] | .b as $b | .parts[] | {b: $b, cost}) as $p ({unpriced: 0};
             if $p.cost == null then .unpriced += 1 else .[$p.b] = ((.[$p.b] // 0) + $p.cost) end)
           | .planned = ([$s[].planned] | add)) as $t
        | ["plan", "work", "plan review", "plan check", "simplify", "code review", "security review", "retro", "other"] as $b
        | "**Cost:** " + ([$b[] | . + " " + (if . == "plan" and ($t.planned // 0) > 0 then $t.plan // 0 else $t[.] end | usd)] | join("; "))
          + "; total " + ([$b[] | $t[.] // 0] | add | usd)
          + "; sessions \($t.planned // 0)+\(($s | length) - ($t.planned // 0)); unpriced \($t.unpriced // 0)."' <<<"$sums")"
    if [[ ${#plans[@]} -eq 1 ]]; then printf '%s\n' "$line"; else printf '%s\t%s\n' "${plan##*/}" "$line"; fi
done
