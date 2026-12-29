# shellcheck shell=bash disable=SC2034 # the names are used by the tests that source it
# A stand-in for `gh` that keeps the cards in files, and the tests' small helpers.
# Sourced by the *-test.sh beside it, which run in CI and on a Mac.
set -uo pipefail
NIGHT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf -- "$T"' EXIT
export STATE="$T/state" NIGHT_RETRY_SECONDS=0 GH_TOKEN=test PUBLIC_TOKEN=test
mkdir -p "$STATE" "$T/bin"
BASE=1111111111111111111111111111111111111111

cat > "$T/bin/gh" <<'PY'
#!/usr/bin/env python3
"""gh over files in $STATE: <n>.json a card as GraphQL gives it, pr-<repo>-<n>.json a PR,
deny a file that makes every write fail, blind one that makes every read of a card fail."""
import json, os, re, subprocess, sys
state, args = os.environ["STATE"], sys.argv[1:]
at = lambda name: os.path.join(state, name)
def load(name):
    with open(at(name), encoding="utf-8") as f: return json.load(f)
def out(data):
    if "--jq" in args:
        said = subprocess.run(["jq", "-r", args[args.index("--jq") + 1]], input=json.dumps(data), encoding="utf-8", capture_output=True)
        sys.stdout.write(said.stdout); sys.exit(said.returncode)
    print(json.dumps(data, ensure_ascii=False)); sys.exit(0)
with open(at("calls"), "a") as f: f.write(" ".join(a for a in args if not a.startswith("query=")) + "\n")
if args[:2] == ["api", "graphql"]:
    number = next((a[7:] for a in args if a.startswith("number=")), None)
    if number is None:
        cards = [load(n) for n in os.listdir(state) if re.fullmatch(r"\d+\.json", n)]
        out({"data": {"repository": {"issues": {"pageInfo": {"hasNextPage": False}, "nodes": [c for c in cards if c["state"] == "OPEN"]}}}})
    if os.path.exists(at("blind")) or not os.path.exists(at(number + ".json")): sys.exit(1)
    out({"data": {"repository": {"issue": load(number + ".json")}}})
path = next(a for a in args if a.startswith("repos/"))
if "PATCH" in args:
    if os.path.exists(at("deny")): sys.exit(1)
    number, new = path.rsplit("/", 1)[1], json.load(sys.stdin)
    card = load(number + ".json")
    for gone in {l["name"] for l in card["labels"]["nodes"]} - set(new.get("labels", [l["name"] for l in card["labels"]["nodes"]])):
        card["timelineItems"]["nodes"].append({"__typename": "UnlabeledEvent", "createdAt": "2026-12-30T02:00:00Z",
            "actor": {"login": "khe-night-cards", "__typename": "Bot"}, "label": {"name": gone}})
    if "labels" in new: card["labels"]["nodes"] = [{"name": n} for n in new["labels"]]
    if "status" in new: card["status"] = {"name": new["status"]}
    if "assignees" in new: card["assignees"]["nodes"] = [{"login": n} for n in new["assignees"]]
    if "body" in new: card["body"] = new["body"]; card["lastEditedAt"] = "2026-12-30T03:00:00Z"
    if new.get("state") == "closed": card["state"] = "CLOSED"
    with open(at(number + ".json"), "w", encoding="utf-8") as f: json.dump(card, f)
    out({})
if "pulls?state=open&head=" in path:
    out([{"html_url": f"https://github.com/{path[6:].split('/pulls')[0]}/pull/7"}] if os.path.exists(at("opened.json")) else [])
if "POST" in args and path.endswith("/pulls"):
    if os.path.exists(at("deny")): sys.exit(1)
    with open(at("opened.json"), "w", encoding="utf-8") as f: json.dump(json.load(sys.stdin), f)
    if os.path.exists(at("lost")): sys.exit(1)
    out({"html_url": f"https://github.com/{path[6:-6]}/pull/7"})
if path.endswith("/commits/main"): out({"sha": "1" * 40})
found = re.fullmatch(r"repos/khelias/([a-z0-9-]+)/pulls/(\d+)", path)
if found and os.path.exists(at(f"pr-{found[1]}-{found[2]}.json")): out(load(f"pr-{found[1]}-{found[2]}.json"))
sys.exit(1)
PY
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

SECTION=$'Tee nupp suuremaks.\n\nAinult README.'
BODY=$'Privaatne esimene rida\n\n### Miks\nPrivaatne põhjus\n\n## Avalik ülesanne\n'"$SECTION"$'\n\n<!-- seis -->\n### Seis\nPrivaatne seis\n<!-- /seis -->\n\n<details><summary>Agendile</summary>\n\nPrivaatne lisa\n\n</details>\n'

# card <number> [<jq change>]: an approved card, then changed.
card() {
  jq -n --argjson n "$1" --arg body "$BODY" '
    {number: $n, title: "Privaatne pealkiri", state: "OPEN", body: $body, lastEditedAt: "2026-12-29T10:00:00Z", status: {name: "Todo"},
     labels: {nodes: [{name: "repo:khe-stories"}, {name: "öösel"}]}, assignees: {nodes: []}, blockedBy: {nodes: []},
     timelineItems: {nodes: [
       {__typename: "LabeledEvent", createdAt: "2026-12-29T09:00:00Z", actor: {login: "khelias", __typename: "User"}, label: {name: "repo:khe-stories"}},
       {__typename: "LabeledEvent", createdAt: "2026-12-29T12:00:00Z", actor: {login: "khelias", __typename: "User"}, label: {name: "öösel"}}]}}
    | '"${2:-.}" > "$STATE/$1.json"
}
# change <number> <jq change>: a card somebody changed meanwhile.
change() { jq "$2" "$STATE/$1.json" > "$T/changed" && mv "$T/changed" "$STATE/$1.json"; }
reset() { rm -rf "$STATE"; mkdir -p "$STATE"; }

passed=0 failed=0
ok() { passed=$((passed + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $*"; }
is() { if [ "$2" = "$3" ]; then ok; else bad "$1: wanted '$3', got '$2'"; fi; }
hasnt() { if grep -qi "$2" <<<"$3"; then bad "$1: holds '$2'"; else ok; fi; }
holds() { if grep -qF -- "$2" <<<"$3"; then ok; else bad "$1: lacks '$2' in: $3"; fi; }
finish() { echo "$(basename "$0"): $passed passed, $failed failed"; [ "$failed" -eq 0 ]; }
