#!/usr/bin/env bash
# Tests of select.sh, approved.sh and scan.sh over saved cards; no network.
# shellcheck source=test-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

# refused <name> <rule> <jq change>: not picked, and back with the operator with a reason
refused() {
  reset; card 5 "$3"
  is "$1" "$("$NIGHT/select.sh" "$T/out" 2>"$T/err")" "[]"
  is "$1, its rule" "$(grep -m1 "^card 5" "$T/err")" "card 5: $2"
  is "$1, goes back" "$(jq -c '[.status.name, any(.labels.nodes[]; .name == "öösel"), .assignees.nodes[].login]' "$STATE/5.json")" '["Todo",false,"khelias"]'
  holds "$1, says why" "Öine agent ei saanud valmis: " "$(jq -r .body "$STATE/5.json")"
  hasnt "$1, output" "privaatne\|peidus" "$(cat "$T/err")"
}
# waits <name> <rule> <jq change>: not picked, and not touched
waits() {
  reset; card 5 "$3"; cp "$STATE/5.json" "$T/before"
  is "$1" "$("$NIGHT/select.sh" "$T/out" 2>"$T/err")" "[]"
  is "$1, its rule" "$(cat "$T/err")" "card 5: $2"
  is "$1, stays as it is" "$(cmp "$STATE/5.json" "$T/before" 2>&1)" ""
}
label='{__typename: "LabeledEvent", createdAt: "2026-12-29T13:00:00Z", actor: {login: "someone", __typename: "User"}, label: {name: "öösel"}}'
refused "label by another actor" not-operator '.timelineItems.nodes[1].actor.login = "someone"'
refused "label by a bot of the operator's name" not-operator '.timelineItems.nodes[1].actor.__typename = "Bot"'
refused "label added again by another actor" not-operator ".timelineItems.nodes += [$label]"
refused "body edited after the label" changed '.lastEditedAt = "2026-12-29T12:00:01Z"'
refused "renamed after the label" changed '.timelineItems.nodes += [{__typename: "RenamedTitleEvent", createdAt: "2026-12-29T12:30:00Z"}]'
refused "repo label changed after it" changed ".timelineItems.nodes += [$label | .label.name = \"repo:khe-sites\" | .actor.login = \"khelias\"]"
waits "blocked" blocked '.blockedBy.nodes = [{state: "OPEN"}]'
waits "running" state '.status.name = "In progress"'
waits "paused" state '.status.name = "Backlog"'
waits "assigned after the label" assigned '.assignees.nodes = [{login: "khelias"}] | .timelineItems.nodes += [{__typename: "AssignedEvent", createdAt: "2026-12-29T12:30:00Z"}]'
waits "assigned to another" assigned '.assignees.nodes = [{login: "someone"}]'
refused "two repos" repo-count '.labels.nodes += [{name: "repo:khe-sites"}]'
refused "a repo not on the list" repo-not-listed '.labels.nodes[0].name = "repo:khe-retk"'
refused "no public section" no-section '.body |= sub("## Avalik ülesanne"; "## Muu")'
refused "two public sections" two-sections '.body |= . + "\n## Avalik ülesanne\nteine\n"'
refused "no end" no-end '.body = "x\n\n## Avalik ülesanne\ntee"'
refused "a private link" private-link '.body |= sub("Ainult README."; "https://github.com/khelias/khe-meta/blob/main/x.md")'
refused "an HTML comment" comment '.body |= sub("Ainult README."; "a <!-- peidus -->")'
refused "a hidden section before the shown one" two-sections '.body = "<!--\n## Avalik ülesanne\npeidus\n## b\n-->\n## Avalik ülesanne:\nnähtav\n\n## c"'
refused "a hidden section alone" comment '.body = "x\n<!--\n## Avalik ülesanne\npeidus\n## b\n-->"'
refused "a link definition" comment '.body |= sub("Ainult README."; "[//]: # (peidus)")'
refused "a hidden section beside an underlined heading" two-sections '.body = "Avalik ülesanne\n---\nnähtav\n\n<?\n## Avalik ülesanne\npeidus\n## b\n?>"'
refused "a processing instruction before it" comment '.body |= "<? peidus ?>\n" + .'
refused "a processing instruction in it" comment '.body |= sub("Ainult README."; "a <?peidus?>")'
refused "a tag in it" comment '.body |= sub("Ainult README."; "a <br x=\"peidus\">")'
refused "a link definition in a list" comment '.body |= sub("Ainult README."; "- [a]: peidus")'
refused "an underlined heading in it" underlined '.body |= sub("Ainult README."; "Privaatsed märkmed\n---\npeidus")'
# shellcheck disable=SC2016 # the backticks are Markdown's
refused "a fence around a fence" open-fence '.body |= sub("Ainult README."; "````\n```\n# peidus\n```\n````")'
refused "a subscription token" scan '.body |= sub("Ainult README."; "sk-ant-" + "oat01-abcdefghijklmnop")'
refused "an open fence" open-fence '.body |= sub("Ainult README."; "```bash\n# privaatne")'
refused "an e-mail" scan '.body |= sub("Ainult README."; "kirjuta mari.maasikas" + "@" + "gmail.com")'
refused "a token" scan '.body |= sub("Ainult README."; "ghp_" + "x7Kd92mQpL4vRt8WzN3bYc6HfJ1sGa5EuT0i")'

reset; card 5
said="$("$NIGHT/select.sh" "$T/good" 2>"$T/err")"
is "approved" "$(jq -c '[.[] | [.id, .card, .repo, .base]]' <<<"$said")" "[[1,5,\"khe-stories\",\"$BASE\"]]"
hasnt "approved, output" privaatne "$said$(cat "$T/err")"
task="$(cat "$T/good/1/task.md")"
holds "the task has the section" "Ainult README." "$task"
# shellcheck disable=SC2016 # the backticks are Markdown's
holds "the task has the checks" '- `npm run typecheck`' "$task"
hasnt "the task has only the section" "privaatne\|seis" "$task"
hasnt "the task has no card number" '\b5\b' "$task"

reset; card 5 ".timelineItems.nodes |= [.[0], (.[1] | .createdAt = \"2026-12-28T12:00:00Z\"), .[1]]"
is "the label added twice counts from the last" "$("$NIGHT/select.sh" "$T/twice" 2>/dev/null | jq length)" 1
reset; card 5 '.body |= sub("\n\n<!-- seis -->(.|\n)*<!-- /seis -->"; "")'
"$NIGHT/select.sh" "$T/fold" >/dev/null 2>&1
hasnt "the fold ends the section" "privaatne\|details" "$(cat "$T/fold/1/task.md")"
reset; card 5 '.body = "x\n\n<details><summary>Agendile</summary>\n\nPrivaatne\n\n## Avalik ülesanne\ntee\n\n</details>\n"'
"$NIGHT/select.sh" "$T/infold" >/dev/null 2>&1
holds "a section inside the fold" "tee" "$(cat "$T/infold/1/task.md")"
hasnt "a section inside the fold" "privaatne\|details" "$(cat "$T/infold/1/task.md")"

reset; card 5 '.body |= "x\n<!-- töö: soov -->\n" + .'
is "cards.py's own comment before it is fine" "$("$NIGHT/select.sh" "$T/wish" 2>/dev/null | jq length)" 1
reset; card 5 '.assignees.nodes = [{login: "khelias"}] | .timelineItems.nodes += [{__typename: "AssignedEvent", createdAt: "2026-12-29T10:30:00Z"}]'
is "the label hands over the operator's card" "$("$NIGHT/select.sh" "$T/mine" 2>/dev/null | jq length)" 1

reset; card 5 '.body |= sub("Ainult README."; "- üks\n- kaks\n\n---\n\nlõpp")'
is "a list and a line across are fine" "$("$NIGHT/select.sh" "$T/list" 2>/dev/null | jq length)" 1

reset; for n in 9 6 7 8; do card "$n"; done
said="$("$NIGHT/select.sh" "$T/four" 2>/dev/null)"
is "four cards capped to the oldest three" "$(jq -c '[.[].card]' <<<"$said")" "[6,7,8]"

pr='{user: {login: "khe-night[bot]"}, head: {ref: "night/1-1"}, state: "closed", merged_at: "2026-12-29T08:00:00Z"}'
recorded='.body |= sub("Privaatne seis"; "Privaatne seis\n\nÖine PR: https://github.com/khelias/khe-stories/pull/3")'
review="$recorded | .status.name = \"In review\" | .labels.nodes |= .[:1]"
reset; card 5 "$review"; jq -n "$pr" > "$STATE/pr-khe-stories-3.json"
"$NIGHT/select.sh" "$T/merged" >/dev/null 2>&1
is "a merged PR's card is closed" "$(jq -r .state "$STATE/5.json")" CLOSED
reset; card 5 "$review"; jq -n "$pr | .user.login = \"khelias\"" > "$STATE/pr-khe-stories-3.json"
"$NIGHT/select.sh" "$T/merged2" >/dev/null 2>&1
is "another's merged PR closes nothing" "$(jq -r .state "$STATE/5.json")" OPEN
reset; card 5 "$review | .body |= . + \"\n### Sinu sammud\n- [x] tehtud\n- [ ] proovi\n\"" ; jq -n "$pr" > "$STATE/pr-khe-stories-3.json"
"$NIGHT/select.sh" "$T/steps" >/dev/null 2>&1
is "a merged PR's card with steps left" "$(jq -c '[.state, .status.name, .assignees.nodes[].login]' "$STATE/5.json")" '["OPEN","Todo","khelias"]'
reset; card 5 "$review | .subIssuesSummary = {total: 2, completed: 1}"; jq -n "$pr" > "$STATE/pr-khe-stories-3.json"
"$NIGHT/select.sh" "$T/parts" >/dev/null 2>&1
is "a merged PR's card with an open part" "$(jq -r .state "$STATE/5.json")" OPEN
reset; card 5 "$review"; jq -n "$pr | .merged_at = null" > "$STATE/pr-khe-stories-3.json"
"$NIGHT/select.sh" "$T/shut" >/dev/null 2>&1
is "a PR closed unmerged goes back" "$(jq -c '[.state, .status.name, .assignees.nodes[].login]' "$STATE/5.json")" '["OPEN","Todo","khelias"]'
hasnt "and is not named any more" "Öine PR" "$(jq -r .body "$STATE/5.json")"
reset; card 5 "$recorded | .status.name = \"In review\""; jq -n "$pr | .merged_at = null" > "$STATE/pr-khe-stories-3.json"
is "labelled again after a closed PR" "$("$NIGHT/select.sh" "$T/relabel" 2>/dev/null | jq length)" 1
reset; card 5 "$recorded"
is "a PR GitHub does not tell of" "$("$NIGHT/select.sh" "$T/unknown" 2>&1 | head -1)" "card 5: unreadable"
reset; card 5 "$recorded"; jq -n "$pr | .state = \"open\" | .merged_at = null" > "$STATE/pr-khe-stories-3.json"
is "an open night PR" "$("$NIGHT/select.sh" "$T/open" 2>&1 | tail -1)" "[]"
is "and it keeps its label" "$(jq -c 'any(.labels.nodes[]; .name == "öösel")' "$STATE/5.json")" true

reset; card 5 '.labels.nodes |= .[:1]'
is "nothing labelled" "$("$NIGHT/select.sh" "$T/none" 2>/dev/null)" '[]'
finish
