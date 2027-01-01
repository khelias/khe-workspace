#!/usr/bin/env bash
# Tests of scripts/second-model.sh and second-model-diff.sh with a stand-in for agy; nothing leaves the machine.
set -uo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0
mkdir -p "$tmp/home" "$tmp/bin"
printf 'Loe see läbi:\n1. "jääb" $HOME\n' > "$tmp/brief.md"
printf ' \n\n' > "$tmp/nothing.md"
cp "$tmp/brief.md" "$tmp/-n"
head -c 30001 /dev/zero | tr '\0' a > "$tmp/long.md"
cat > "$tmp/bin/agy" <<'P'
#!/usr/bin/env bash
if [ "$1" = usage ]; then
    printf 'Claude and GPT models\tWeekly Limit Remaining\t3%%\t\nGemini Models\tWeekly Limit Remaining\t%s\t2027-01-06\n' "${LEFT-84%}"
    exit
fi
{ printf '%s\n' "$@"; echo "files here: $(ls -A | wc -l | tr -d ' ')"; echo "key: ${GEMINI_API_KEY:-none}${AGY_ADC_AUTH:-}"; git rev-parse --git-dir 2>/dev/null && echo "in a repo"; } > "$SEEN"
case "${FAKE:-}" in
    fail) echo "limit reached" >&2; exit 1 ;;
    empty) echo ;;
    *) echo "3 | jääb sõelale" ;;
esac
P
chmod +x "$tmp/bin/agy"

run() { HOME=$tmp/home SEEN=$tmp/seen PATH="$1" bash scripts/second-model.sh "${@:2}" 2>&1; }
check() { # name, wanted exit, wanted text, got exit, got text
    if [ "$4" = "$2" ] && [[ "$5" == *"$3"* ]]; then echo "ok   $1"
    else echo "FAIL $1: exit $4, wanted $2 and \"$3\"; $5"; fails=$((fails + 1)); fi
}
with=$tmp/bin:$PATH
without=$(printf '%s\n' "$PATH" | tr ':' '\n' | while read -r d; do [ -x "$d/agy" ] || printf '%s:' "$d"; done)

out=$(GEMINI_API_KEY=paid AGY_ADC_AUTH=1 run "$with" "$tmp/brief.md"); check "prints the answer" 0 "3 | jääb sõelale" $? "$out"
seen=$(cat "$tmp/seen")
check "sends the brief as it is written" 0 "$(cat "$tmp/brief.md")" 0 "$seen"
for rule in read_file write_file command mcp read_url execute_url download_url; do
    check "denies $rule" 0 "\"$rule(*)\"" 0 "${seen#*\"deny\":}"
done
check "buys no credits" 0 '"useG1Credits":false' 0 "$seen"
check "passes no paid key on" 0 "|key: none|" 0 "|$(grep '^key' "$tmp/seen")|"
check "starts in an empty folder" 0 "files here: 0" 0 "$seen"
case "$seen" in *"in a repo"*) r=1 ;; *) r=0 ;; esac
check "starts outside every repo" 0 "" $r "$seen"
script=$PWD/scripts/second-model.sh
out=$(cd "$tmp" && HOME=$tmp/home SEEN=$tmp/seen PATH="$with" bash "$script" -n < /dev/null 2>&1)
check "a brief named like an option is read" 0 "$(cat "$tmp/brief.md")" $? "$(cat "$tmp/seen")"
out=$(FAKE=fail run "$with" "$tmp/brief.md"); check "a failed call says why" 1 "limit reached" $? "$out"
out=$(FAKE=empty run "$with" "$tmp/brief.md"); check "an empty answer is a failure" 1 "empty answer" $? "$out"
out=$(run "$without" "$tmp/brief.md"); check "no agy is said, not hidden" 3 "no second model here" $? "$out"
out=$(run "$with" "$tmp/nothing.md"); check "an empty brief is refused" 2 "usage" $? "$out"
out=$(run "$with" "$tmp"); check "a folder is refused" 2 "usage" $? "$out"
out=$(run "$with" "$tmp/long.md"); check "a brief too long for Windows is refused" 2 "split it" $? "$out"

# a change of a public repo
repo=$tmp/khe-geo-worktree
git init -q "$repo"
g() { git -C "$repo" -c user.name=t -c user.email=t@example.com "$@"; }
g remote add origin https://github.com/khelias/khe-geo.git
echo 'const a = 1;' > "$repo/a.js"; g add a.js; g commit -q -m one
echo 'const a = 2; // staged' > "$repo/a.js"; g add a.js
echo 'const a = 3; // not staged' > "$repo/a.js"
diff() { rm -f "$tmp/seen"; HOME=$tmp/home XDG_CACHE_HOME=$tmp/cache SEEN=$tmp/seen PATH="$with" bash scripts/second-model-diff.sh "$@" 2>&1; }
unsent() { if [ -e "$tmp/seen" ]; then echo "FAIL $1: it was sent"; fails=$((fails + 1)); fi; }

out=$(diff "$repo" "a counts to two"); check "a public change is read" 0 "3 | jääb sõelale" $? "$out"
check "the staged change is what is sent" 0 "const a = 2; // staged" 0 "$(cat "$tmp/seen")"
check "with what it is for" 0 "a counts to two" 0 "$(cat "$tmp/seen")"
case "$(cat "$tmp/seen")" in *"not staged"*) r=1 ;; *) r=0 ;; esac; check "and nothing unstaged" 0 "" $r ""
out=$(diff "$repo" "why" HEAD -- a.js); check "a range and a path can be named" 0 "jääb" $? "$out"
check "and are read" 0 "// not staged" 0 "$(cat "$tmp/seen")"
out=$(diff "$repo" "why" -- a.js); check "a path alone is read as staged" 0 "jääb" $? "$out"
check "and not as it stands now" 0 "const a = 2; // staged" 0 "$(cat "$tmp/seen")"
for bad in "--no-index" "--output=$tmp/out" "--color=always"; do
    out=$(diff "$repo" "why" "$bad"); check "git's option $bad is refused" 2 "usage" $? "$out"; unsent "$bad"
done
out=$(diff "$repo" "why" nosuchcommit); check "an unknown commit is wrong use" 2 "could not read" $? "$out"; unsent "unknown commit"
out=$(diff "$repo" "why" -- nothing.js); check "no change is said" 2 "no change to read" $? "$out"; unsent "no change"
out=$(LEFT=29% diff "$repo" "why"); check "the week's reserve is kept" 3 "29% of Gemini's week" $? "$out"; unsent "reserve"
out=$(LEFT= diff "$repo" "why"); check "an unknown limit is not spent" 3 "could not be read" $? "$out"; unsent "unknown limit"
for i in $(seq 12); do echo x; done >> "$tmp/cache/khe/second-model/$(date +%F)"
out=$(diff "$repo" "why"); check "the sixteenth read of a day waits" 3 "15 reads are used" $? "$out"; unsent "sixteenth"
rm -r "$tmp/cache"
g remote set-url origin https://github.com/khelias/khe-meta.git
out=$(diff "$repo" "why"); check "a private repo is refused" 2 "not public" $? "$out"; unsent "private repo"
g remote set-url origin https://example.com/client/khe-geo.git
out=$(diff "$repo" "why"); check "a stranger's repo of the same name is refused" 2 "not public" $? "$out"; unsent "stranger"
at=@
g remote set-url origin "https://user:hunter2${at}github.com/khelias/khe-geo.git"
out=$(diff "$repo" "why"); check "a remote with a password is refused" 2 "not public" $? "$out"; unsent "password"
case "$out" in *hunter2*) r=1 ;; *) r=0 ;; esac; check "and the password is not shown" 0 "" $r ""
g remote set-url origin git@github.com:khelias/khe-geo.git
# a private repo inside the public one
git init -q "$repo/inner"
i() { git -C "$repo/inner" -c user.name=t -c user.email=t@example.com "$@"; }
echo 'inner one' > "$repo/inner/b"; i add b; i commit -q -m one
g add inner 2>/dev/null; g commit -q -m inner
echo 'inner secret' > "$repo/inner/b"; i add b; i commit -q -m two
g config diff.submodule diff
out=$(diff "$repo" "why" HEAD -- inner)
check "a repo inside is named by its commit" 0 "Subproject commit" 0 "$(cat "$tmp/seen" 2>/dev/null)"
case "$(cat "$tmp/seen" 2>/dev/null)" in *"inner secret"*) r=1 ;; *) r=0 ;; esac; check "and not opened" 0 "" $r ""
g config color.ui always
printf '3900101%s\n' 0006 > "$repo/a.js" # at the start of a line, where a colour code would touch it
out=$(diff "$repo" "why" HEAD); check "personal data stays here" 2 "nothing was sent" $? "$out"; unsent "personal data"
printf 'const token = "ghp_%s";\n' "x7Kq2LmZ9""vRt4WbN8cYp3HdJ6sFg1AeU5oTi" > "$repo/a.js"
out=$(diff "$repo" "why" HEAD); check "a secret stays here" 2 "nothing was sent" $? "$out"; unsent "secret"
head -c 40000 /dev/zero | tr '\0' b > "$repo/a.js"
out=$(diff "$repo" "why" HEAD); check "a change that is too big is refused" 2 "over 30 KB" $? "$out"; unsent "too big"
[ "$fails" = 0 ]
