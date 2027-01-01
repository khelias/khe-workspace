#!/usr/bin/env bash
# Tests of scripts/second-model.sh with a stand-in for agy; nothing leaves the machine.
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
[ "$fails" = 0 ]
