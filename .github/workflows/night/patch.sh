#!/usr/bin/env bash
# Turns the work tree a model left into a patch, with nothing of it run or trusted: the
# files go into a fresh clone, and its own .git (nested ones too) stays behind.
#
#   patch.sh <repo> <base sha> <work tree> <notes dir> <out dir>
#
# Writes <out>/change.patch, and <out>/summary.md and <out>/blocked.md when they exist.
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
[ $# -eq 5 ] || die "usage: $0 <repo> <base sha> <work tree> <notes dir> <out dir>"
repo="$1" base="$2" tree="$3" notes="$4" out="$5"

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
g() { git -C "$tmp" -c core.hooksPath=/dev/null "$@"; }
git init -q "$tmp"
g fetch -q --depth 1 "${NIGHT_GITHUB:-https://github.com}/$OWNER/$repo" "$base"
g checkout -q --detach FETCH_HEAD
# By content: a file changed within the second and of the same length looks unchanged by date.
rsync -a --checksum --delete --exclude=.git --exclude=/.sources --exclude=node_modules "$tree/" "$tmp/"
g add -A
# Claude's sandbox leaves these at the root, empty, when the repo has none; apply.sh would refuse
# the whole change for them. By name, so that no empty file the task asked for goes missing.
for f in .gitmodules .npmrc .yarnrc .yarnrc.yml bunfig.toml pnpm-lock.yaml yarn.lock; do
  if [ -f "$tmp/$f" ] && [ ! -L "$tmp/$f" ] && [ ! -s "$tmp/$f" ] && ! g cat-file -e "HEAD:$f" 2>/dev/null; then
    g rm -q --cached --ignore-unmatch -- "$f"
    echo "left out the sandbox's empty $f"
  fi
done
g diff --cached --binary --no-ext-diff --no-textconv > "$out/change.patch"
for f in summary.md blocked.md; do
  if [ -f "$notes/$f" ] && [ ! -L "$notes/$f" ]; then cp "$notes/$f" "$out/$f"; fi
done
