#!/usr/bin/env bash
# Runs apply.sh for each build whose card is still as it was approved.
#
#   post.sh <results dir> <out.jsonl>     stdin the list of `cards.sh recheck`
#
# Appends one line per card, {card} and what apply.sh said, as soon as it is known, so
# an opened PR is not lost when a later one fails. A card with no "ok" opens no PR.
# <results dir> has result-<id>/ and review-<id>/ as their jobs uploaded them, so no
# build can write into another's, nor its own review.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
[ $# -eq 2 ] || die "usage: $0 <results dir> <out.jsonl>"

while IFS=$'\t' read -r ok id card repo base rule; do
  said="$(jq -nc --arg rule "$rule" '{result: "refused", rule: $rule}')"
  if [ "$ok" = true ]; then
    rm -f "$1/result-$id/review.md"
    if [ -d "$1/result-$id" ] && [ -f "$1/review-$id/review.md" ]; then cp "$1/review-$id/review.md" "$1/result-$id/review.md"; fi
    said="$("$NIGHT_DIR/apply.sh" "$1/result-$id" "$id" "$repo" "$base" "$card" </dev/null)" || said='{"result":"refused","rule":"failed"}'
  fi
  jq -c --argjson n "$card" '{card: $n} + .' <<<"$said" >> "$2"
  jq -r '"\(.result) \(.rule // "")"' <<<"$said"
done < <(jq -r '.[] | [(.ok == true), .id, .card, .repo, .base, (.rule // "changed")] | @tsv')
