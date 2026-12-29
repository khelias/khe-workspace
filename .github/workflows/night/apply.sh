#!/usr/bin/env bash
# Turns one build's patch into a pull request, in the model-free job `post`. All it
# reads was written by a model, so nothing of it is run and every rule is checked here.
#
#   apply.sh [--dry-run] <result dir> <id> <repo> <base sha> <card number>
#
# Prints one line of JSON: {"result": "pr", url, draft, line}, {"result": "question",
# text}, or {"result": "refused", rule}. --dry-run pushes nothing and prints the PR
# instead. The patch is applied to git's index only, never to files, and the commit
# is made with no hook. Env: GH_TOKEN of the khe-night App, GITHUB_RUN_ID.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

MAX_BYTES=204800 MAX_FILES=40
dry=false
if [ "${1:-}" = --dry-run ]; then dry=true; shift; fi
[ $# -eq 5 ] || die "usage: $0 [--dry-run] <result dir> <id> <repo> <base sha> <card number>"
dir="$1" id="$2" repo="$3" base="$4" card="$5"
[[ "$id" =~ ^[0-9]+$ && "$card" =~ ^[0-9]+$ && "$base" =~ ^[0-9a-f]{40}$ ]] || die "bad arguments"
night_repos | grep -qx -- "$repo" || die "$repo is not in repos.txt"
github="${NIGHT_GITHUB:-https://github.com}"

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
refuse() { jq -nc --arg rule "$1" '{result: "refused", rule: $rule}'; exit 0; }
# A regular UTF-8 file with something in it.
has() { [ -f "$dir/$1" ] && [ ! -L "$dir/$1" ] && grep -q '[^[:space:]]' "$dir/$1" && iconv -f UTF-8 -t UTF-8 "$dir/$1" >/dev/null 2>&1; }
private() { grep -qiE "khe-meta|(^|[^[:alnum:]&])#$card([^0-9]|\$)|issues/$card([^0-9]|\$)" "$1"; }

[ -d "$dir" ] || refuse failed

if has blocked.md; then
  grep -m1 '[^[:space:]]' "$dir/blocked.md" | jq -Rr '.[0:200]' > "$tmp/question"
  if private "$tmp/question" || ! scan "$tmp/question"; then refuse text-scan; fi
  jq -nc --rawfile text "$tmp/question" '{result: "question", text: ($text | rtrimstr("\n"))}'
  exit 0
fi

# The patch.
patch="$dir/change.patch"
if [ ! -f "$patch" ] || [ -L "$patch" ] || [ ! -s "$patch" ]; then refuse empty; fi
[ "$(wc -c < "$patch")" -le "$MAX_BYTES" ] || refuse too-big
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
git init -q "$tmp/repo"
g() { git -C "$tmp/repo" -c core.hooksPath=/dev/null "$@"; }
g fetch -q --depth 1 "$github/$OWNER/$repo" "$base" || die "$repo at $base could not be fetched"
g read-tree "$base"
g apply --cached --whitespace=nowarn - < "$patch" 2>/dev/null || refuse patch

files=0
while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
  files=$((files + 1))
  read -r from to _ sha _ <<<"${meta#:}"
  # A plain or an executable file, new, changed or gone, never from one to the other.
  case "$from:$to" in
    100644:100644|100755:100755|000000:100644|000000:100755|100644:000000|100755:000000) ;;
    *) refuse file-kind ;;
  esac
  [[ "$path" != *[[:cntrl:]]* ]] || refuse path
  lower="$(tr '[:upper:]' '[:lower:]' <<<"$path")"
  # What decides how agents, hooks, installs and updates behave stays the operator's.
  case "/$lower" in
    /.github/*|*/.claude/*|*/.agents/*|*/.codex/*|*/.husky/*|*/.git/*) refuse path ;;
    */agents.md|*/claude.md|*/gemini.md|*/claude.local.md|*/agents.override.md) refuse path ;;
    */.gitmodules|*/.gitattributes|*/.mcp.json|*/.npmrc|*/.yarnrc*|*/bunfig.toml|*/.envrc) refuse path ;;
    */.githooks/*|*/.pre-commit-config.*|*/.vscode/*|*/.idea/*|*/.devcontainer/*|*/.devcontainer.json) refuse path ;;
    */.cursor/*|*/.cursorrules|*/.windsurf*|*/.aider*|*/opencode.json*|*/.opencode/*|*/.gemini/*) refuse path ;;
    */renovate.json|*/renovate.json5|*/.renovaterc*|/repos/repos.yaml) refuse path ;;
    # What switches a scan off, and what a repo's workflow runs with a key in hand.
    */.grype.y*ml|*/.gitleaks*|/scripts/pin-homelab.sh) refuse path ;;
  esac
  # khe-bunny-tales' deploy runs these on the home server as they are (khe-stories AGENTS.md, build/place.ts).
  if [ "$repo" = khe-stories ]; then
    case "$lower" in build/*|src/content.ts|src/builds.ts|src/offline-names.ts) refuse path ;; esac
  fi
  # It runs the house, and no check reads it before the merge.
  [ "$repo" != khe-home-assistant ] || [[ "$lower" != config/* ]] || refuse path
  # The scan cannot read a binary file, so none gets through; git's own test looks at the start only.
  if [ "$to" != 000000 ]; then
    g cat-file blob "$sha" > "$tmp/blob"
    if [ "$(LC_ALL=C tr -dc '\000' < "$tmp/blob" | wc -c)" -gt 0 ] || ! iconv -f UTF-8 -t UTF-8 "$tmp/blob" >/dev/null 2>&1; then refuse binary; fi
  fi
  printf '%s\n' "$path" >> "$tmp/paths"
done < <(g diff-index --cached --raw -z --no-renames "$base")
[ "$files" -gt 0 ] || refuse empty
[ "$files" -le "$MAX_FILES" ] || refuse too-big
# Headers included: a line "++ x" also starts with +++ in a diff.
g diff-index --cached -p --text --no-renames --no-ext-diff --no-textconv "$base" | sed -n 's/^+//p' | cat "$tmp/paths" - > "$tmp/added"
scan "$tmp/added" || refuse patch-scan

# The text: the PR's title, the card's line, an empty line, the body.
has summary.md || refuse text
tr -d '\r' < "$dir/summary.md" > "$tmp/summary"
# No brackets: the title is the commit's message, where "[skip ci]" is an order.
title="$(sed -n 1p "$tmp/summary" | sed 's/^#* *//' | tr -d '[]')"
line="$(sed -n 2p "$tmp/summary")"
sed 1,2d "$tmp/summary" > "$tmp/body"
if [ -z "$title" ] || [ -z "$line" ] || ! grep -q '^#* *\**TL;DR' "$tmp/body"; then refuse text; fi
[ "$(jq -rn --arg t "$title" --arg l "$line" --rawfile b "$tmp/body" '($t | length) <= 100 and ($l | length) <= 200 and ($b | length) <= 8000')" = true ] || refuse text
# Ready only when the whole review keeps to its form and nothing in it is important.
draft=true
if has review.md; then
  # Through a file: a grep that stops early would break the pipe and read as "nothing found".
  tr -d '\r' < "$dir/review.md" | sed '/^[[:space:]]*$/d' > "$tmp/review"
  grep -vqE '^- (minor|none): ' "$tmp/review" || draft=false
  { printf '\n## Review\n\nBy a second model that saw only the task and the change:\n\n'; jq -Rrs '.[0:4000]' "$dir/review.md"; } >> "$tmp/body"
else
  printf '\nThe second model did not finish its review, so this is a draft.\n' >> "$tmp/body"
fi
if [ "$repo" = khe-stories ]; then
  printf '\nA red "Server image" check is most often a new hole in the base image, not this change.\n' >> "$tmp/body"
fi
printf '%s\n%s\n' "$title" "$line" | cat - "$tmp/body" > "$tmp/text"
if private "$tmp/text" || ! scan "$tmp/text"; then refuse text-scan; fi
title="$(jq -rn -L "$NIGHT_DIR" --arg t "$title" 'include "words"; $t | quiet')"
jq -Rrs -L "$NIGHT_DIR" 'include "words"; quiet' "$tmp/body" > "$tmp/pr"

if $dry; then
  printf 'title: %s\ndraft: %s\n\n' "$title" "$draft" >&2
  cat "$tmp/pr" >&2
  jq -nc --arg line "$line" --argjson draft "$draft" '{result: "pr", url: "dry-run", draft: $draft, line: $line}'
  exit 0
fi

: "${GH_TOKEN:?}" "${GITHUB_RUN_ID:?}"
branch="night/$GITHUB_RUN_ID-${GITHUB_RUN_ATTEMPT:-1}-$id"
export GIT_AUTHOR_NAME="${CODE_BOT}[bot]" GIT_AUTHOR_EMAIL="${CODE_BOT_ID}+${CODE_BOT}[bot]@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
commit="$(g commit-tree "$(g write-tree)" -p "$base" -m "$title")"
# shellcheck disable=SC2016 # the helper reads the token from the environment, so no command line shows it
g -c credential.helper='!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f' \
  push -q "$github/$OWNER/$repo" "$commit:refs/heads/$branch" 2>/dev/null || refuse push
payload="$(jq -nc --arg title "$title" --arg head "$branch" --rawfile body "$tmp/pr" --argjson draft "$draft" \
  '{title: $title, head: $head, base: "main", body: $body, draft: $draft}')"
url=
for try in 1 2 3; do
  [ "$try" -eq 1 ] || sleep "${NIGHT_RETRY_SECONDS:-10}"
  url="$(gh api -X POST "repos/$OWNER/$repo/pulls" --input - --jq .html_url <<<"$payload" 2>/dev/null)" && break
  # Opened, but the answer was lost.
  url="$(gh api "repos/$OWNER/$repo/pulls?state=open&head=$OWNER:$branch" --jq '.[0].html_url // empty' 2>/dev/null)" || url=
  [ -z "$url" ] || break
done
[[ "$url" =~ ^https://github\.com/$OWNER/$repo/pull/[0-9]+$ ]] || refuse push
jq -nc --arg url "$url" --arg line "$line" --argjson draft "$draft" '{result: "pr", url: $url, draft: $draft, line: $line}'
