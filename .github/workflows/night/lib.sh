# shellcheck shell=bash disable=SC2034 # the names are used by the scripts that source it
# Shared by the night agent's scripts; sourced, never run. Nothing here prints a
# card's title or text: this repo's logs, outputs and artifacts are public.
set -euo pipefail

NIGHT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OWNER=khelias
CARDS_REPO=khelias/khe-meta
NIGHT_LABEL='öösel'
CARDS_BOT=khe-night-cards
CODE_BOT=khe-night
CODE_BOT_ID=374762905
# The line on a card that names its night PR; select.sh reads it back.
PR_LINE='Öine PR:'

die() { echo "$(basename "$0"): $*" >&2; exit 2; }

for c in jq gh; do command -v "$c" >/dev/null || die "needs $c"; done

sha256() { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }

# The repos of repos.txt, one per line.
night_repos() { sed -n 's/^\([a-z0-9-]\{1,\}\) .*/\1/p' "$NIGHT_DIR/repos.txt"; }

# The check commands of one repo, one per line.
night_checks() {
  awk -v r="$1" '$1 == r { sub(/^[^ ]+ /, ""); n = split($0, c, /; */); for (i = 1; i <= n; i++) print c[i] }' "$NIGHT_DIR/repos.txt"
}

# Whether scan.sh finds nothing in a file; a scan that cannot run is not a clean one.
scan() {
  local rc=0
  "$NIGHT_DIR/scan.sh" "$1" >&2 || rc=$?
  [ "$rc" -le 1 ] || die "the scan could not run"
  return "$rc"
}

# One card with everything approved.jq judges, read in one query.
# shellcheck disable=SC2016 # GraphQL's variables, not the shell's
CARD_QUERY='query($number: Int!) { repository(owner: "khelias", name: "khe-meta") { issue(number: $number) {
  number title state body lastEditedAt status { name } subIssuesSummary { total completed }
  labels(first: 50) { nodes { name } } assignees(first: 10) { nodes { login } }
  blockedBy(first: 50) { nodes { state } }
  timelineItems(last: 100, itemTypes: [LABELED_EVENT, UNLABELED_EVENT, RENAMED_TITLE_EVENT, ASSIGNED_EVENT]) { nodes { __typename
    ... on LabeledEvent { createdAt actor { login __typename } label { name } }
    ... on UnlabeledEvent { createdAt actor { login __typename } label { name } }
    ... on AssignedEvent { createdAt }
    ... on RenamedTitleEvent { createdAt } } } } } }'
card_json() {
  local try out
  for try in 1 2 3; do
    [ "$try" -eq 1 ] || sleep "${NIGHT_RETRY_SECONDS:-10}"
    out="$(gh api graphql -F number="$1" -f query="$CARD_QUERY" 2>/dev/null)" || continue
    jq -e '.data.repository.issue // empty' <<<"$out" && return 0
  done
  return 1
}
