#!/usr/bin/env bash
# Tests of cards.sh over saved cards; no network.
# shellcheck source=test-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

now() { jq -c '[.status.name, [.labels.nodes[].name], [.assignees.nodes[].login]]' "$STATE/$1.json"; }
body() { jq -r .body "$STATE/$1.json"; }
# take: what select.sh found, taken
take() {
  "$NIGHT/cards.sh" take <<<"$found" 2>>"$T/log"
}
: > "$T/log"

reset; card 5
found="$("$NIGHT/select.sh" "$T/tasks" 2>/dev/null)"
taken="$(take)"
is "taken" "$(jq -c '[(.taken | map(.card)), .failed]' <<<"$taken")" "[[5],[]]"
is "the label is dropped before the build" "$(now 5)" '["In progress",["repo:khe-stories"],[]]'
list="$(jq -c .taken <<<"$taken")"
is "unchanged since" "$("$NIGHT/cards.sh" recheck <<<"$list" 2>>"$T/log" | jq -c 'map([.id, .card, .ok])')" '[[1,5,true]]'
touch "$STATE/blind"
is "a card that cannot be read did not change" "$("$NIGHT/cards.sh" recheck <<<"$list" 2>>"$T/log" | jq -c 'map([.ok, .rule])')" '[[false,"unreadable"]]'
is "nor when it is taken" "$("$NIGHT/cards.sh" take <<<"$found" 2>>"$T/log" | jq -c .failed)" '[{"card":5,"rule":"unreadable"}]'
rm "$STATE/blind"
is "nothing left to pick" "$("$NIGHT/select.sh" "$T/again" 2>/dev/null)" "[]"

url=https://github.com/khelias/khe-stories/pull/7
five='[{"card":5}]'
# In a variable: bash 3.2 would expand the braces inside "$(...)".
pr="$(jq -nc --arg url "$url" '[{card: 5, result: "pr", url: $url, draft: false, line: "Nupp on <b>suurem"}]')"
is "a PR is written" "$("$NIGHT/cards.sh" finish "$pr" <<<"$five" 2>>"$T/log")" '[{"card":5,"written":true}]'
is "a PR waits for the operator's look" "$(now 5)" '["In review",["repo:khe-stories"],["khelias"]]'
is "the first line" "$(body 5 | head -1)" "Vaata öise agendi PR üle ja liida: $url, 5 min"
is "the wish is kept" "$(body 5 | sed -n 2p)" "<!-- töö: Privaatne esimene rida -->"
holds "the note is kept" "### Seis~Privaatne seis~~Öine PR: $url - Nupp on  b suurem~<!-- /seis -->~~<details>" "$(body 5 | tr '\n' '~')"
is "one Seis block" "$(body 5 | grep -c '### Seis')" 1
is "scripts/cards.py reads its wish" "$(body 5 | python3 -c '
import sys; sys.path.insert(0, sys.argv[1]); import cards
print(cards.with_wish(sys.stdin.read()).split("\n")[0])' "$NIGHT/../../../scripts")" "Privaatne esimene rida"

for how in '.lastEditedAt = "2026-12-29T23:00:00Z"' '.labels.nodes += [{name: "öösel"}]' '.state = "CLOSED"' '.status.name = "Todo"' \
  '.timelineItems.nodes += [{__typename: "RenamedTitleEvent", createdAt: "2026-12-30T02:10:00Z"}]'; do
  reset; card 5; list="$(take | jq -c .taken)"
  change 5 "$how"
  is "changed in between: $how" "$("$NIGHT/cards.sh" recheck <<<"$list" 2>>"$T/log" | jq -c 'map([.id, .card, .ok])')" '[[1,5,false]]'
done

reset; card 5 '.lastEditedAt = "2026-12-29T23:00:00Z"'
is "changed before it was taken" "$("$NIGHT/cards.sh" take <<<"$found" 2>>"$T/log")" '{"taken":[],"failed":[{"card":5,"rule":"changed"}]}'
is "and it keeps its label" "$(now 5)" '["Todo",["repo:khe-stories","öösel"],[]]'

reset; card 5; touch "$STATE/deny"
is "a failed take" "$(take)" '{"taken":[],"failed":[{"card":5,"rule":"not-taken"}]}'
is "tried three times" "$(grep -c PATCH "$STATE/calls")" 3

reset; card 5 '.assignees.nodes = [{login: "khelias"}]'; take >/dev/null
is "a taken card is nobody's" "$(now 5)" '["In progress",["repo:khe-stories"],[]]'
"$NIGHT/cards.sh" finish '[{"card":5,"result":"question","text":"Kumb?"}]' <<<"$five" >/dev/null 2>>"$T/log"
change 5 '.timelineItems.nodes += [{__typename: "AssignedEvent", createdAt: "2026-12-30T03:00:00Z"},
  {__typename: "LabeledEvent", createdAt: "2026-12-30T08:00:00Z", actor: {login: "khelias", __typename: "User"}, label: {name: "öösel"}}] | .labels.nodes += [{name: "öösel"}]'
is "a question answered by the label" "$("$NIGHT/approved.sh" 5 | jq -r .repo)" khe-stories

reset; card 5; take >/dev/null; change 5 '.body += "\n**Töös:** laptop 2026-12-30 khe-stories"'
is "a card a session holds is left alone" "$("$NIGHT/cards.sh" finish "$pr" <<<"$five" 2>>"$T/log")" '[{"card":5,"written":false}]'
reset; card 5 '.status.name = "In progress" | .labels.nodes |= .[:1]'
is "a running card not taken here is left alone" "$("$NIGHT/cards.sh" finish "$pr" <<<"$five" 2>>"$T/log")" '[{"card":5,"written":false}]'

reset; card 5; take >/dev/null; touch "$STATE/deny"
is "a failed write after an opened PR" "$("$NIGHT/cards.sh" finish "$pr" <<<"$five" 2>>"$T/log")" '[{"card":5,"written":false}]'

reset; card 5; take >/dev/null
"$NIGHT/cards.sh" finish '[{"card":5,"result":"refused","rule":"path"}]' <<<"$five" >/dev/null 2>>"$T/log"
is "a refused patch goes back" "$(now 5)" '["Todo",["repo:khe-stories"],["khelias"]]'
holds "with its reason" "Öine agent ei saanud valmis: muudatus puudutab kaitstud faili" "$(body 5)"

reset; card 5; take >/dev/null; "$NIGHT/cards.sh" finish '[]' <<<"$five" >/dev/null 2>>"$T/log"
is "a build with no result is not left running" "$(now 5)" '["Todo",["repo:khe-stories"],["khelias"]]'

reset; card 5; take >/dev/null; change 5 '.body = "Õhtune rida\n\n<details><summary>Agendile</summary>\n\nlisa\n\n</details>"'
"$NIGHT/cards.sh" finish "$pr" <<<"$five" >/dev/null 2>>"$T/log"
holds "the block goes before the fold, whole" "~<!-- /seis -->~~<details><summary>Agendile</summary>~~lisa~~</details>" "$(body 5 | tr '\n' '~')"

reset; card 5; take >/dev/null; change 5 '.body = "## Avalik ülesanne\ntee\n\n## b"'
"$NIGHT/cards.sh" finish "$pr" <<<"$five" >/dev/null 2>>"$T/log"
is "a card that opens with the section keeps it" "$(body 5 | grep -c '^## Avalik ülesanne')" 1

reset; card 5; take >/dev/null; change 5 '.body = "Rida"'
long="$(printf 'ä%.0s' $(seq 1 300)) <!-- x"
"$NIGHT/cards.sh" finish "$(jq -nc --arg t "$long" '[{card: 5, result: "question", text: $t}]')" <<<"$five" >/dev/null 2>>"$T/log"
is "a long question is cut" "$(body 5 | grep 'küsib' | jq -Rr 'length')" 218
is "a card with one line keeps its form" "$(body 5 | grep -c 'seis -->')" 2

reset; card 5; take >/dev/null; change 5 '.status.name = "In review" | .body = "uus"'
is "a card taken over is left alone" "$("$NIGHT/cards.sh" finish '[]' <<<"$five" 2>>"$T/log")" '[{"card":5,"written":false}]'
is "and its text stays" "$(body 5)" uus
hasnt "no title or text in the log" "privaatne\|avalik" "$(cat "$T/log")"

reset; card 5; take >/dev/null; "$NIGHT/cards.sh" finish "$(jq -c '.[0].draft = true' <<<"$pr")" <<<"$five" >/dev/null 2>>"$T/log"
holds "a draft says so" "Loe öise agendi mustandi märkusi" "$(body 5 | head -1)"
hasnt "no title or text in the log" "privaatne\|avalik" "$(cat "$T/log")"
finish
