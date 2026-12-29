#!/usr/bin/env bash
# Tests of patch.sh, apply.sh, post.sh and checks.sh over a repo made here; no network.
# shellcheck source=test-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
export NIGHT_GITHUB="$T/github" GITHUB_RUN_ID=12345678901
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

for repo in khe-stories khe-home-assistant; do
  origin="$NIGHT_GITHUB/khelias/$repo"
  git init -q -b main "$origin"
  git -C "$origin" config uploadpack.allowAnySHA1InWant true
  (cd "$origin" && mkdir -p src .github config && echo one > README.md && echo a > src/a.ts && echo x > .github/x.yml &&
    echo r > AGENTS.md && echo c > config/c.yaml && echo '#!/bin/sh' > run.sh && git add -A && git commit -qm base)
done
stories="$NIGHT_GITHUB/khelias/khe-stories"
base="$(git -C "$stories" rev-parse main)"

good_summary=$'Say what the button does\nNupu nimi on selgem\n\nTL;DR: The button has a clearer name. Undo: revert.\n'
# make <shell run in a clone>: a result directory, made as the build job makes it
make() {
  rm -rf "$T/work" "$T/notes" "$T/result"; mkdir "$T/notes" "$T/result"
  git clone -q "$stories" "$T/work" 2>/dev/null
  printf '%s' "$good_summary" > "$T/notes/summary.md"
  (cd "$T/work" && eval "$1")
  "$NIGHT/patch.sh" khe-stories "$base" "$T/work" "$T/notes" "$T/result"
  echo "- minor: none" > "$T/result/review.md"
}
apply() { "$NIGHT/apply.sh" "$@" "$T/result" 1 khe-stories "$base" 115 2>"$T/err"; }
rule() { is "$1" "$(apply --dry-run)" "{\"result\":\"refused\",\"rule\":\"$2\"}"; }

make 'echo two > README.md'
is "a good patch" "$(apply --dry-run | jq -c '[.result, .draft, .line]')" '["pr",false,"Nupu nimi on selgem"]'
holds "the server image line" "Server image" "$(cat "$T/err")"
make 'echo two > README.md; touch .gitmodules .npmrc .yarnrc .yarnrc.yml bunfig.toml pnpm-lock.yaml yarn.lock .nojekyll'
is "the sandbox's empty files stay out, another empty one goes in" "$(sed -n 's/^diff --git a\/.* b\///p' "$T/result/change.patch" | paste -sd, -)" ".nojekyll,README.md"
is "a patch beside them" "$(apply --dry-run | jq -r .result)" pr
make 'touch .npmrc yarn.lock'; rule "nothing but the sandbox's files" empty
make 'mkdir -p src; touch src/.npmrc'; rule "an empty .npmrc deeper" path
make 'touch .envrc'; rule "an empty settings file the sandbox does not leave" path
make 'git mv README.md docs.md'; is "a plain rename" "$(apply --dry-run | jq -r .result)" pr

make ':'; rule "an empty patch" empty
make 'head -c 210000 /dev/zero | tr "\0" "a" > big.txt'; rule "over 200 KB" too-big
# shellcheck disable=SC2016 # expanded inside make
make 'for i in $(seq 41); do echo $i > f$i; done'; rule "over 40 files" too-big
make 'ln -s /etc/passwd link'; rule "a symlink" file-kind
make 'chmod +x README.md'; rule "a mode change" file-kind
make ':'
(cd "$T/work" && git update-index --add --cacheinfo "160000,$base,sub" && git diff --cached --binary) > "$T/result/change.patch"; rule "a submodule" file-kind
make 'echo "[submodule]" > .gitmodules'; rule ".gitmodules" path
make 'mkdir -p d && echo "* filter=x" > d/.gitattributes'; rule ".gitattributes" path
make 'echo y > .github/y.yml'; rule ".github" path
make 'mkdir -p build && echo x > build/place.ts'; rule "what runs on the home server" path
make 'echo x > src/content.ts'; rule "what it imports" path
make 'git mv .github/x.yml x.yml'; rule "a rename from .github" path
make 'mkdir -p .claude && echo x > .claude/settings.json'; rule ".claude" path
make 'mkdir -p docs/.Claude && echo x > docs/.Claude/x'; rule ".claude in other letters, deeper" path
make 'mkdir -p src && echo x > src/AGENTS.md'; rule "AGENTS.md" path
make 'echo x > CLAUDE.md'; rule "CLAUDE.md" path
make 'echo x > GEMINI.md'; rule "GEMINI.md" path
make 'echo "{}" > renovate.json'; rule "renovate.json" path
make 'mkdir -p repos && echo x > repos/repos.yaml'; rule "repos.yaml" path
make 'mkdir -p .husky && echo x > .husky/pre-push'; rule "a git hook" path
for f in .npmrc .mcp.json .envrc .agents/x .codex/x .githooks/pre-push .vscode/tasks.json .devcontainer/x .cursor/rules .cursorrules \
  opencode.json bunfig.toml .yarnrc.yml .pre-commit-config.yaml .renovaterc.json CLAUDE.local.md AGENTS.override.md .grype.yaml .gitleaks.toml scripts/pin-homelab.sh; do
  make "mkdir -p \"\$(dirname $f)\" && echo x > $f"; rule "$f" path
done
make 'printf "\0\1\2" > pic.png'; rule "a binary file" binary
make 'yes text | head -c 9000 > late.txt; printf "\0" >> late.txt'; rule "a binary file whose start is text" binary
make 'printf "caf\351" > latin.txt'; rule "a file that is not UTF-8" binary
# shellcheck disable=SC2016 # expanded inside make
make 'printf "\0" > 0.png; for i in $(seq 38); do echo $i > "$(printf "a%.0s" $(seq 200))$i"; done'; rule "a binary file before many others" binary
make ': > "mari.maasikas""@""gmail.com"'; rule "an e-mail as a file's name" patch-scan
make 'echo "mari.maasikas""@""gmail.com" >> README.md'; rule "an e-mail in the patch" patch-scan
make 'echo "++ mari.maasikas""@""gmail.com" >> README.md'; rule "an e-mail on a line like a header" patch-scan
make 'echo "ghp_""x7Kd92mQpL4vRt8WzN3bYc6HfJ1sGa5EuT0i" >> README.md'; rule "a token in the patch" patch-scan
make 'echo two > README.md'; echo garbage > "$T/result/change.patch"; rule "no patch at all" patch

make 'echo x >> config/c.yaml'; is "config/ elsewhere" "$(apply --dry-run | jq -r .result)" pr
house="$(git -C "$NIGHT_GITHUB/khelias/khe-home-assistant" rev-parse main)"
listed="$T/listed"; mkdir -p "$listed/.github/workflows"; cp -R "$NIGHT" "$listed/.github/workflows/night"
echo "khe-home-assistant bash scripts/check.sh" >> "$listed/.github/workflows/night/repos.txt"
is "config/ in khe-home-assistant" "$("$listed/.github/workflows/night/apply.sh" --dry-run "$T/result" 1 khe-home-assistant "$house" 115 2>/dev/null)" '{"result":"refused","rule":"path"}'
"$NIGHT/apply.sh" --dry-run "$T/result" 1 khe-retk "$base" 115 >/dev/null 2>&1; is "a repo not on the list" $? 2

make 'echo two > README.md'
rm "$T/result/summary.md"; rule "no text" text
printf 'Title only\n' > "$T/result/summary.md"; rule "half a text" text
printf '%0101d\nrida\n\nTL;DR: x\n' 0 > "$T/result/summary.md"; rule "a long title" text
printf 'Title\n%0201d\n\nTL;DR: x\n' 0 > "$T/result/summary.md"; rule "a long line" text
printf 'Title\nrida\n\nTL;DR: x\n%08001d\n' 0 > "$T/result/summary.md"; rule "a long text" text
printf '%s\nSee khelias/khe-meta.\n' "$good_summary" > "$T/result/summary.md"; rule "a private link" text-scan
printf '%s\nFor #115.\n' "$good_summary" > "$T/result/summary.md"; rule "the card's number" text-scan
printf '%s\nAsk mari.maasikas%sgmail.com\n' "$good_summary" @ > "$T/result/summary.md"; rule "an e-mail in the text" text-scan
printf '%s\nThanks @someone, see #12 and https://github.com/a/b/issues/3, fixes GH-5, &#64;someone.\n' "$good_summary" > "$T/result/summary.md"; apply --dry-run >/dev/null
hasnt "no mention and no reference" '@someone\|#12\|//github.com/a\|GH-5\|&#64' "$(cat "$T/err")"
printf '%s' "$good_summary" > "$T/result/summary.md"
echo "- important: it breaks" > "$T/result/review.md"; is "an important finding makes a draft" "$(apply --dry-run | jq .draft)" true
for how in '1. important: x' '### Important' '- [important] x' 'All good.'; do
  printf -- '- minor: y\n%s\n' "$how" > "$T/result/review.md"; is "a review out of form: $how" "$(apply --dry-run | jq .draft)" true
done
printf '[skip ci] A title\nrida\n\nTL;DR: x\n' > "$T/result/summary.md"; apply --dry-run >/dev/null
holds "no order in the title" "title: skip ci A title" "$(cat "$T/err")"
printf '%s' "$good_summary" > "$T/result/summary.md"
{ echo "- important: x"; yes "- minor: a longer finding that fills the pipe between two programs" | head -1500; } > "$T/result/review.md"
is "an important finding before many others" "$(apply --dry-run | jq .draft)" true
rm "$T/result/review.md"; is "no review makes a draft" "$(apply --dry-run | jq .draft)" true

make ':'; printf '\nKumb nupp?\nteine rida\n' > "$T/result/blocked.md"
is "a blocked path" "$(apply)" '{"result":"question","text":"Kumb nupp?"}'
is "no result" "$("$NIGHT/apply.sh" "$T/nowhere" 1 khe-stories "$base" 115)" '{"result":"refused","rule":"failed"}'

# What the model left beside its files stays behind.
make 'git init -q nested; echo n > nested/f; git config filter.x.clean "touch '"$T"'/ran"; printf "#!/bin/sh\ntouch '"$T"'/ran\n" > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit; ln -sf /etc/hosts ../notes/summary.md'
holds "a nested repo's file is a plain file" "nested/f" "$(cat "$T/result/change.patch")"
hasnt "no .git in the patch" '\.git/' "$(cat "$T/result/change.patch")"
is "nothing of it ran" "$(ls "$T/ran" 2>/dev/null)" ""
is "a link is no summary" "$(ls "$T/result/summary.md" 2>/dev/null)" ""

# For real, against the repo made here.
make 'echo two > README.md; echo "echo HOOKED > '"$T"'/hooked" > .git/hooks/pre-push; chmod +x .git/hooks/pre-push'
is "the PR" "$(apply | jq -c '[.result, .url]')" '["pr","https://github.com/khelias/khe-stories/pull/7"]'
is "its branch" "$(git -C "$stories" show night/12345678901-1-1:README.md)" two
is "its author" "$(git -C "$stories" log -1 --format='%an' night/12345678901-1-1)" "khe-night[bot]"
is "one commit on the base" "$(git -C "$stories" rev-parse night/12345678901-1-1^)" "$base"
is "the PR's branches" "$(jq -c '[.head, .base]' "$STATE/opened.json")" '["night/12345678901-1-1","main"]'
is "no hook ran" "$(ls "$T/hooked" 2>/dev/null)" ""

# The answer lost, then no answer at all.
rm "$STATE/opened.json"; touch "$STATE/lost"
is "an opened PR whose answer was lost" "$(GITHUB_RUN_ATTEMPT=2 apply | jq -r .url)" https://github.com/khelias/khe-stories/pull/7
rm "$STATE/opened.json" "$STATE/lost"; touch "$STATE/deny"
is "a PR that would not open" "$(GITHUB_RUN_ATTEMPT=3 apply)" '{"result":"refused","rule":"push"}'
rm "$STATE/deny"; git -C "$stories" branch -q -D night/12345678901-2-1 night/12345678901-3-1
is "a branch that is there already" "$(apply)" '{"result":"refused","rule":"push"}'

# post.sh: a PR only for a card that is still approved.
mkdir "$T/results"; for i in 2 3 4; do cp -R "$T/result" "$T/results/result-$i"; done
mkdir "$T/results/result-4/5" "$T/results/review-4"; echo "- important: x" > "$T/results/review-4/review.md"
jq -nc --arg b "$base" '[{id: 2, card: 12, ok: false, rule: "unreadable"}, {id: 3, card: 13}, {id: 4, card: 14, ok: true}, {id: 5, card: 15, ok: true}, {id: 6, card: 16, ok: true, repo: "khe-retk"}]
  | map({repo: "khe-stories", base: $b} + .)' > "$T/list"
"$NIGHT/post.sh" "$T/results" "$T/posted" < "$T/list" >/dev/null 2>&1
is "one PR and four refusals" "$(jq -c '[.card, .rule // .result]' "$T/posted" | tr '\n' ' ')" '[12,"unreadable"] [13,"changed"] [14,"pr"] [15,"failed"] [16,"failed"] '
is "the review of the review job counts" "$(jq -s '.[2].draft' "$T/posted")" true
is "only its branch" "$(git -C "$stories" branch --list 'night/*' --format='%(refname:short)' | tr '\n' ' ')" "night/12345678901-1-1 night/12345678901-1-4 "

# <command> <whether it failed>, in the order they ran
jq -nR '[inputs | split("\t") | {id: (input_line_number | tostring), command: .[0], bad: (.[1] == "bad")}
  | {type: "assistant", message: {content: [{type: "tool_use", name: "Bash", id, input: {command}}]}},
    {type: "user", message: {content: [{type: "tool_result", tool_use_id: .id, is_error: .bad}]}}]' > "$T/run.json" <<'RUNS'
npm run lint	bad
npm run lint	ok
npm test	ok
npm test 2>&1 | tail -5	ok
npm run typecheck | tee x	bad
python3 -m unittest discover -s reader -q	bad
npm run build:x	ok
RUNS
is "how each check ended" "$("$NIGHT/checks.sh" "$T/run.json" khe-stories)" "npm run lint: passed
npm run typecheck: last seen in a longer command, which failed or was denied
npm test: last seen in a longer command, which ended well
python3 -m unittest discover -s reader -q: failed
npm run build: not run"
finish
