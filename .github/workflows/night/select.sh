#!/usr/bin/env bash
# Picks tonight's cards, in the model-free job `select`.
#
#   select.sh <dir>
#
# Settles the cards whose night PR was merged or closed, then takes the oldest NIGHT_MAX_CARDS
# (3) cards that approved.sh lets through and writes, for each, <dir>/<id>/task.md:
# the repo, its check commands and the card's public section, nothing else of the
# card. A labelled card that breaks a rule goes back to the operator with the reason; one
# that only has to wait (blocked, running, its last PR still open) keeps its label.
# Prints [{id, card, repo, base, hash}] and logs a card by its number and rule alone,
# since the log is public.
# Env: GH_TOKEN of the khe-night-cards App, PUBLIC_TOKEN any token, for public repos.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

out="${1:-}"
[ -n "$out" ] || die "usage: $0 <dir>"
: "${PUBLIC_TOKEN:?}"
max="${NIGHT_MAX_CARDS:-3}"
mkdir -p "$out"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

# shellcheck disable=SC2016 # GraphQL's variables, not the shell's
list='query($endCursor: String) { repository(owner: "khelias", name: "khe-meta") {
  issues(first: 100, after: $endCursor, states: OPEN) { pageInfo { hasNextPage endCursor }
    nodes { number body status { name } labels(first: 50) { nodes { name } } } } } }'
gh api graphql --paginate -f query="$list" > "$tmp/pages" 2>/dev/null || die "the cards could not be listed"
# number, whether it has the label, its status and its night PR, if any
jq -sr --arg label "$NIGHT_LABEL" --arg line "$PR_LINE" '
  [.[].data.repository.issues.nodes[]] | sort_by(.number)[]
  | [.number, any(.labels.nodes[]; .name == $label), (.status.name // "Todo"),
     ([(.body // "") | split("\n")[] | select(startswith($line))
       | capture("https://github\\.com/khelias/(?<r>[a-z0-9-]+)/pull/(?<n>[0-9]+)") | "\(.r)/\(.n)"] | last // "-")]
  | @tsv' "$tmp/pages" > "$tmp/cards" || die "the cards could not be read"

# open, merged, closed, other for what is no PR of the night agent's, unknown when
# GitHub did not say.
pr_state() {
  GH_TOKEN="$PUBLIC_TOKEN" gh api "repos/$OWNER/${1%/*}/pulls/${1#*/}" 2>/dev/null |
    jq -er --arg bot "${CODE_BOT}[bot]" 'if .user.login == $bot and (.head.ref | startswith("night/"))
      then (if .merged_at then "merged" else .state end) else "other" end' 2>/dev/null || echo unknown
}

cards='[]' id=0
refuse() {
  echo "card $1: $2" >&2
  case "$2" in
    closed|no-label|blocked|assigned|state|pr-open|unreadable) ;;
    *) "$NIGHT_DIR/cards.sh" refused "$1" "$2" || true ;;
  esac
}
while IFS=$'\t' read -r number labelled status pr; do
  was=other
  if [ "$pr" != - ] && { [ "$labelled" = true ] || [ "$status" = "In review" ]; }; then was="$(pr_state "$pr")"; fi
  if [ "$labelled" = false ]; then
    case "$was" in merged|closed) "$NIGHT_DIR/cards.sh" "$was" "$number" >&2 || true ;; esac
    continue
  fi
  case "$was" in
    open) refuse "$number" pr-open; continue ;;
    unknown) refuse "$number" unreadable; continue ;;
    merged|closed) [ "$status" != "In review" ] || "$NIGHT_DIR/cards.sh" requeue "$number" >&2 || true ;;
  esac
  rc=0
  said="$("$NIGHT_DIR/approved.sh" "$number" "$tmp/section")" || rc=$?
  case "$rc" in
    0) ;;
    1) refuse "$number" "$said"; continue ;;
    *) refuse "$number" unreadable; continue ;;
  esac
  scan "$tmp/section" || { refuse "$number" scan; continue; }
  [ "$id" -lt "$max" ] || { echo "card $number: next night" >&2; continue; }

  repo="$(jq -r .repo <<<"$said")"
  base=
  for try in 1 2 3; do
    [ "$try" -eq 1 ] || sleep "${NIGHT_RETRY_SECONDS:-10}"
    base="$(GH_TOKEN="$PUBLIC_TOKEN" gh api "repos/$OWNER/$repo/commits/main" --jq .sha 2>/dev/null)" && break
  done
  [[ "$base" =~ ^[0-9a-f]{40}$ ]] || { refuse "$number" unreadable; continue; }
  id=$((id + 1))
  mkdir -p "$out/$id"
  {
    printf '# The task\n\nRepository: %s\n\nIts check commands, each run on its own:\n\n' "$repo"
    # shellcheck disable=SC2016 # the backticks are Markdown's
    night_checks "$repo" | sed 's/.*/- `&`/'
    printf '\n## What is wanted\n\n'
    cat "$tmp/section"
  } > "$out/$id/task.md"
  cards="$(jq -c --argjson id "$id" --argjson n "$number" --arg base "$base" '. + [{id: $id, card: $n, base: $base} + $said]' \
    --argjson said "$said" <<<"$cards")"
done < "$tmp/cards"

echo "$cards"
