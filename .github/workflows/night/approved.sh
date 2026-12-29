#!/usr/bin/env bash
# Whether one khe-meta card is the night agent's work (approved.jq has the rules).
#
#   approved.sh <number> [<file for the public section>]
#   approved.sh --taken <hash> <number>     after cards.sh took it: still the same text
#
# Prints {"repo","hash"} and exits 0, or the rule that refused it and exits 1; 2
# when it cannot tell. Env: GH_TOKEN of the khe-night-cards App.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mode=ready want=
if [ "${1:-}" = --taken ]; then mode=taken; want="$2"; shift 2; fi
number="${1:-}" file="${2:-}"
[[ "$number" =~ ^[0-9]+$ ]] || die "usage: $0 [--taken <hash>] <number> [<file>]"

card="$(card_json "$number")" || die "card $number could not be read"
repos="$(night_repos | jq -R . | jq -s .)"
said="$(jq --arg mode "$mode" --arg label "$NIGHT_LABEL" --arg operator "$OWNER" --arg bot "$CARDS_BOT" \
  --argjson repos "$repos" -f "$NIGHT_DIR/approved.jq" <<<"$card" 2>/dev/null)" || die "card $number could not be judged"
refuse() { echo "$1"; exit 1; }
rule="$(jq -r '.rule // empty' <<<"$said")"
[ -z "$rule" ] || refuse "$rule"

repo="$(jq -r .repo <<<"$said")"
hash="$(jq -r '.repo + "\n" + .text' <<<"$said" | sha256)"
[ "$mode" = ready ] || [ "$hash" = "$want" ] || refuse changed
[ -z "$file" ] || jq -r .text <<<"$said" > "$file"
jq -nc --arg repo "$repo" --arg hash "$hash" '{repo: $repo, hash: $hash}'
