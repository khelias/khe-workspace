#!/usr/bin/env bash
# The night agent's only writes to khe-meta's cards. Not scripts/cards.py: that prints
# titles, and it lies outside this folder, which only the operator pushes.
#
#   cards.sh take      stdin [{id, card, repo, base, hash}]: each still approved card
#                      loses the label and runs; prints {"taken": [...], "failed": [{card, rule}]}
#   cards.sh recheck   stdin the taken list: prints it with "ok" on each, and the "rule" of
#                      one that is not; writes nothing
#   cards.sh finish <results>   stdin a list with "card", <results> [{card, result, url, draft, line|text|rule}]:
#                      a PR's card goes to the operator's look, any other back to the
#                      operator with the question or the reason; prints [{card, written}]
#   cards.sh merged <number>    its PR was merged: closed, or back to the operator when
#                               their steps or a part of it are still open
#   cards.sh closed <number>    its PR was closed unmerged: back to the operator
#   cards.sh requeue <number>   the same, but the operator has labelled it again
#   cards.sh refused <number> <rule>   the operator gave it, but it breaks a rule: back to them
#
# Logs a card's number and how it went, nothing else. A write is read back and tried
# three times, and never over what somebody else changed meanwhile.
# Env: GH_TOKEN of the khe-night-cards App.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# What a write must not trample.
state='[.title, .body, .state, .status.name, ([.labels.nodes[].name] | sort), ([.assignees.nodes[].login] | sort)]'

# write <the card as read> <payload>
write() {
  local was="$1" payload="$2" number try now
  number="$(jq -r .number <<<"$was")"
  for try in 1 2 3; do
    [ "$try" -eq 1 ] || sleep "${NIGHT_RETRY_SECONDS:-10}"
    gh api -X PATCH "repos/$CARDS_REPO/issues/$number" --input - <<<"$payload" >/dev/null 2>&1 || true
    now="$(card_json "$number")" || break
    # shellcheck disable=SC2016 # jq's variables, not the shell's
    if jq -e --argjson want "$payload" 'def tidy: gsub("\r\n?"; "\n") | gsub("\\s+$"; "");
      ($want.status == null or .status.name == $want.status)
      and ($want.labels == null or ([.labels.nodes[].name] | sort) == ($want.labels | sort))
      and ($want.assignees == null or ([.assignees.nodes[].login] | sort) == ($want.assignees | sort))
      and ($want.body == null or (.body | tidy) == ($want.body | tidy))
      and ($want.state == null or .state == "CLOSED")' <<<"$now" >/dev/null 2>&1; then
      echo "card $number: written" >&2
      return 0
    fi
    [ "$(jq -c "$state" <<<"$now")" = "$(jq -c "$state" <<<"$was")" ] || break
  done
  echo "card $number: not written" >&2
  return 1
}

# Whether the card runs because this agent took it, and no session holds it.
ours() {
  jq -e --arg label "$NIGHT_LABEL" --arg bot "$CARDS_BOT" '
    ([.timelineItems.nodes[] | select((.__typename == "LabeledEvent" or .__typename == "UnlabeledEvent") and .label.name == $label)]
      | sort_by(.createdAt) | map(select(.__typename == "UnlabeledEvent")) | last) as $dropped
    | .state == "OPEN" and .status.name == "In progress" and $dropped.actor.login == $bot
      and ((.body // "") | contains("**Töös:**") | not)' <<<"$1" >/dev/null
}

take_one() {
  local number="$1" hash="$2" said card rc=0
  said="$("$NIGHT_DIR/approved.sh" "$number" 2>/dev/null)" || rc=$?
  [ "$rc" -le 1 ] || { echo unreadable; return 1; }
  if [ "$rc" -eq 1 ] || [ "$(jq -r .hash <<<"$said")" != "$hash" ]; then echo changed; return 1; fi
  card="$(card_json "$number")" || { echo unreadable; return 1; }
  write "$card" "$(jq -c --arg label "$NIGHT_LABEL" \
    '{status: "In progress", assignees: [], labels: [.labels.nodes[].name | select(. != $label)]}' <<<"$card")" || { echo not-taken; return 1; }
}

# give <the card as read> <item>: hands it to the operator as cards.jq words it
give() {
  local card="$1" item="$2" body
  body="$(jq -r -L "$NIGHT_DIR" --arg pr_line "$PR_LINE" --arg body "$(jq -r '.body // ""' <<<"$card")" -f "$NIGHT_DIR/cards.jq" <<<"$item")" || return 1
  write "$card" "$(jq -c --arg label "$NIGHT_LABEL" --arg operator "$OWNER" --arg body "$body" \
    --arg status "$(jq -r 'if .result == "pr" then "In review" else "Todo" end' <<<"$item")" \
    '{status: $status, labels: [.labels.nodes[].name | select(. != $label)], assignees: [$operator], body: $body}' <<<"$card")"
}

finish_one() {
  local number card
  number="$(jq -r .card <<<"$1")"
  card="$(card_json "$number")" || { echo "card $number: unreadable" >&2; return 1; }
  # Someone took it over during the night: their word stands.
  ours "$card" || { echo "card $number: left as it is" >&2; return 1; }
  give "$card" "$1"
}

verb="${1:-}"
case "$verb" in
  take)
    while IFS= read -r item; do
      number="$(jq -r .card <<<"$item")"
      if why="$(take_one "$number" "$(jq -r .hash <<<"$item")")"; then
        jq -c '{taken: .}' <<<"$item"
      else
        jq -nc --argjson n "$number" --arg rule "$why" '{failed: {card: $n, rule: $rule}}'
      fi
    done < <(jq -c '.[]') | jq -sc '{taken: map(.taken // empty), failed: map(.failed // empty)}'
    ;;
  recheck)
    while IFS= read -r item; do
      number="$(jq -r .card <<<"$item")"
      rc=0
      said="$("$NIGHT_DIR/approved.sh" --taken "$(jq -r .hash <<<"$item")" "$number" 2>/dev/null)" || rc=$?
      case "$rc" in 0) rule= ;; 1) rule=changed ;; *) rule=unreadable ;; esac
      echo "card $number: ${rule:-unchanged}" >&2
      jq -c --arg rule "$rule" '. + if $rule == "" then {ok: true} else {ok: false, rule: $rule} end' <<<"$item"
    done < <(jq -c '.[]') | jq -sc .
    ;;
  finish)
    [ $# -eq 2 ] || die "finish takes the results"
    while IFS= read -r item; do
      written=true
      finish_one "$item" || written=false
      jq -c --argjson written "$written" '{card, written: $written}' <<<"$item"
    done < <(jq -c -L "$NIGHT_DIR" --argjson results "$2" 'include "words"; outcomes(.; $results)[]') | jq -sc .
    ;;
  merged|closed|requeue|refused)
    [[ "${2:-}" =~ ^[0-9]+$ ]] || die "$verb takes a card's number"
    card="$(card_json "$2")" || die "card $2 could not be read"
    # The operator's steps, and the card's parts, as `cards.py done` looks at them.
    left="$(jq -r '((.body // "") | gsub("\r\n?"; "\n") | split("\n### Sinu sammud\n")[1:][0] // "" | (split("\n#")[0] // "") | test("(^|\n)- \\[ \\] "))
      or ((.subIssuesSummary.total // 0) > (.subIssuesSummary.completed // 0))' <<<"$card")"
    case "$verb:$left" in
      merged:false) write "$card" '{"state":"closed","state_reason":"completed","status":"Done"}' ;;
      merged:*) give "$card" '{"rule":"steps-left"}' ;;
      closed:*) give "$card" '{"rule":"pr-closed"}' ;;
      requeue:*) write "$card" '{"status":"Todo"}' ;;
      refused:*) give "$card" "$(jq -nc --arg rule "${3:-failed}" '{rule: $rule}')" ;;
    esac
    ;;
  *) die "usage: $0 take|recheck|finish <results>|merged <n>|closed <n>|requeue <n>|refused <n> <rule>" ;;
esac
