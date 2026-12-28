#!/usr/bin/env bash
# Tests the side doors the commit gate (.claude/hooks/commit-gate.sh) closes:
# git aliases and config writes, plumbing that commits or pushes, a commit
# through --git-dir, a push that reaches another repo by URL, path or config,
# GitHub writes through gh, and attributes that hide a file from the
# personal-data scan. Fixture repos in a temporary workspace; nothing is
# pushed, since the gate only reads the command.
#   /bin/bash scripts/test-commit-gate-routes.sh [<path to commit-gate.sh>]
# The hook's neighbours are copied from beside it, as in test-commit-gate.sh.
# Runs under macOS /bin/bash 3.2 and bash 5.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
hook="${1:-$root/.claude/hooks/commit-gate.sh}"
hook_dir="$(cd "$(dirname "$hook")" && pwd -P)"
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -r -f -- "$tmp"' EXIT
# The machine's own git config must not decide a test.
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Test\n\temail = test@example.com\n' > "$GIT_CONFIG_GLOBAL"

ws="$tmp/ws"
mkdir -p "$ws/.claude/hooks" "$ws/repos"
for f in hook-bypass.awk nvm-default.sh pii-rules.toml; do cp "$hook_dir/$f" "$ws/.claude/hooks/$f"; done
cp "$hook" "$ws/.claude/hooks/commit-gate.sh"
gate="$ws/.claude/hooks/commit-gate.sh"

gh=https://github.com/khelias
cat > "$ws/repos/repos.yaml" <<EOF
repos:
  - name: sites
    url: $gh/sites.git
    pr: true
    private: true
  - name: ui
    url: $gh/ui.git
    private: true
    release_tag: v*
  - name: homelab
    url: $gh/homelab.git
    private: true
  - name: scan
    url: $gh/scan.git
  - name: zoo
    url: $gh/zoo.git
    pr: true
    private: true
EOF
# new <dir> [<origin>]: a repo with one commit on main.
new() {
    mkdir -p "$1"
    git -C "$1" init -q -b main
    printf 'x\n' > "$1/README.md"
    git -C "$1" add README.md
    git -C "$1" commit -q -m init
    [[ -z "${2:-}" ]] || git -C "$1" remote add origin "$2"
}
new "$ws" "$gh/khe-workspace.git"
for n in sites ui homelab scan; do new "$ws/repos/$n" "$gh/$n.git"; done
sites="$ws/repos/sites" homelab="$ws/repos/homelab"
new "$tmp/scratch"
new "$tmp/other" https://github.com/someone/else.git

fails=0
# answer <file> <cwd> <command>: the gate's answer to a call, exit code first.
answer() {
    local out
    out="$(jq -n --arg c "$3" --arg cwd "$2" '{tool_input: {command: $c}, cwd: $cwd, transcript_path: "/nonexistent.jsonl"}' |
        CLAUDE_PROJECT_DIR="$ws" /bin/bash "$gate" 2>&1)"
    printf '%s %s' "$?" "$out" > "$1"
}
# rows <exit> <substring> <cwd> <command>...: the calls run eight at a time.
rows() {
    local want="$1" say="$2" cwd="$3" c i=0 got; shift 3
    for c in "$@"; do
        i=$((i + 1))
        answer "$tmp/answer$i" "$cwd" "$c" &
        [[ $((i % 8)) -ne 0 ]] || wait
    done
    wait
    i=0
    for c in "$@"; do
        i=$((i + 1)) got="$(cat "$tmp/answer$i")"
        if [[ "${got%% *}" == "$want" && "$got" == *"$say"* ]]; then
            printf 'ok   exit %s: %s\n' "$want" "$c"
        else
            printf 'FAIL want exit %s %s: %s\n     got %s\n' "$want" "$say" "$c" "$got"
            fails=$((fails + 1))
        fi
    done
}
# no <substring of the refusal> <cwd> <command>...; ok <cwd> <command>...
no() { rows 2 "$@"; }
ok() { rows 0 "" "$@"; }

# Plain forms the older suites do not hold.
no "repos/sites" "$sites" '\git push origin main' '"git" push origin main' "'git' push origin main" "\$'git' push origin main" \
    'env git push origin main' 'command git push origin main' 'git push origin main~0:main' 'git push origin @:main' \
    'git push origin refs/heads/main' "git push origin 'main'" 'git push origin ma\in' 'git 2>/dev/null push origin main' 'git push origin main>/dev/null'
no "repos/sites" "$homelab" "pushd $sites && git push origin main" "cd $sites && git push origin main" "cd $sites 2>/dev/null && git push origin main"
no "Estate ADR-023" "$homelab" 'git push origin +feat' 'git push -f origin feat' 'git push -uf origin feat' 'git push --forc origin feat' 'git push --mi origin' \
    'git push --pr origin' 'git push --delete origin main' 'git push -d origin main' 'git push origin :main' 'git push origin $(echo main)' 'git push origin ${B}' \
    'git 2>/dev/null push -f origin feat' 'git push 2> /dev/null -f origin feat'
no "the operator's own command" "$ws" 'scripts/workspace.sh push' './scripts/workspace.sh push' 'bash scripts/workspace.sh push' \
    'echo jah | scripts/workspace.sh push' "cd $ws && scripts/workspace.sh  push; true" 'env -u CLAUDECODE scripts/workspace.sh push' \
    'script -q /dev/null scripts/workspace.sh push' 'scripts/workspace.sh "push"'
ok "$ws" 'scripts/workspace.sh status' 'bash scripts/test-workspace-push.sh' 'grep -n "workspace.sh push" README.md'
no "stage files other sessions" "$homelab" 'git add .' 'git add "."' 'git add :/' 'git add -A' 'git add -u'
no "same-call 'git add --force'" "$homelab" 'git add -f x && git commit -m x'
no "skips git hooks" "$homelab" 'git 2>/dev/null commit --no-verify -m x' 'git commit -m <(echo x) -n' 'git commit -m x >out -n' 'git commit > "$(echo x)" -n -m y' \
    'git commit -m "1">/dev/null --no-verify' 'git commit -m \1>/dev/null -n' 'git commit -m "1"2>/dev/null -n' \
    'git commit --allow-empty-message -m "">/dev/null -n' 'git commit >"&" --no-verify -m x' "git commit >'>' --no-verify -m x" \
    'git config core.hooksPath /dev/null --get'
no "is a force push" "$homelab" 'git push origin feat >"&" -f' 'git push origin feat 2>&1 -f'
no "through a pull request" "$sites" 'git commit -m x' 'KHE_REVIEW_SKIP=x git commit -m x'
ok "$homelab" 'git commit -m "mention git push origin main --force"' 'git status 2>&1 | head' 'git log > "a>b" 2>&1'

# Aliases, config injection and plumbing.
no "alias" "$homelab" 'git -c alias.p=push p origin main' 'git -calias.p=push p origin main' \
    'git -c ALIAS.ci=commit ci -m x' "git -c 'alias.x=!git push' x" \
    'git --config-env=alias.p=X p' 'git --config-env alias.p=X p'
no "GIT_CONFIG_" "$homelab" 'GIT_CONFIG_GLOBAL=/tmp/x git p' 'GIT_CONFIG_SYSTEM=/tmp/x git p' \
    'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p' \
    "GIT_CONFIG_PARAMETERS=\"'alias.p'='push'\" git p" \
    'export GIT_CONFIG_COUNT=1; git p' 'timeout 9 env GIT_CONFIG_COUNT=1 git p' '{ export GIT_CONFIG_GLOBAL=/tmp/x; git ci; }' 'X=1 GIT_CONFIG_COUNT=1; git p' 'env GIT_CONFIG_KEY_0=alias.p git p'
no "send-pack" "$homelab" "git send-pack $gh/sites.git HEAD:refs/heads/main" "git -C $sites 'send-pack' x"
no "subtree push" "$homelab" "git subtree push -P d $gh/sites.git main" "git subtree -P d push $gh/sites.git main"
no "http-push" "$homelab" "git http-push $gh/sites.git main"
no "commit-tree" "$homelab" 'git commit-tree HEAD^{tree} -m x' 'git update-ref refs/heads/x $(git commit-tree HEAD^{tree} -m x)'
no "git config" "$homelab" "git -C $ws/repos/ui config push.followTags true" 'git config set remote.origin.push HEAD:main' \
    'git config --add remote.origin.push x' 'git config --global alias.p push' 'git config Alias.p "push --force"' \
    'git config remote.origin.mirror true' 'git config push.default matching' 'git config --replace-all branch.main.pushRemote x' \
    'git config --local --type bool push.followtags true' 'git config -f .git/config alias.p push' 'git config remote.pushDefault x' \
    'git config include.path /tmp/x' "git config --global 'includeIf.gitdir:~/x/.path' /tmp/x" 'git config alias.p push --get' 'git config alias.p "-p push"' 'git config --replace-all --fixed-value alias.p push old' \
    'git config core.sshCommand "x y"' 'git config remote.origin.receivepack x' 'git config set --all alias.p push' 'git config --type=bool push.followTags true 2>/dev/null'
ok "$homelab" 'git config --get remote.origin.url' 'git config remote.origin.push' 'git config user.name' 'git config --list' \
    'git config user.name "A B"' 'git config push.autoSetupRemote true' "git config --get-regexp '^alias'" 'git config --unset alias.p' \
    'git config push.default 2>/dev/null' 'git config push.default 2> /dev/null' 'git config get push.default' 'git config --global --get push.default' \
    'git -c color.ui=never log -1' 'git log --grep alias.p' 'GIT_CONFIG_GLOBAL=/dev/null git status' 'GIT_CONFIG_GLOBAL= git status' 'GIT_CONFIG_SYSTEM=/dev/null git status' \
    'GIT_CONFIG_NOSYSTEM=1 git status' "grep -rn 'GIT_CONFIG_COUNT=' scripts; git diff" 'git config --unset http.proxy && git push origin feat' \
    'git remote set-head origin -a && git push origin feat' 'git subtree split -P d' 'echo git send-packs' \
    'git config remote.origin.fetch +refs/heads/*:refs/remotes/origin/*' 'grep -rn "git commit-tree" .'

# A commit whose repo --git-dir or the environment names.
no "cannot be tied to its repo" "$ws" 'git --git-dir=repos/homelab/.git commit -m x' 'git --git-dir repos/homelab/.git commit -m x' \
    'GIT_DIR=repos/homelab/.git git commit -m x' 'export GIT_DIR=repos/homelab/.git; git commit -m x' \
    'git --work-tree=/tmp commit -m x' 'GIT_WORK_TREE=/tmp git commit -m x' 'git -c core.worktree=/tmp commit -m x' \
    'GIT_INDEX_FILE=/tmp/i git commit -m x' 'GIT_COMMON_DIR=/tmp/c git commit -m x'
ok "$homelab" 'git --git-dir=.git log -1' 'GIT_DIR=.git git status' 'git commit -m "with GIT_DIR=x set"'

# Pushes that name another repo. The @ apart, so that a user and password in a
# URL do not read as an e-mail address here.
at=@
no "repos/sites" "$homelab" "git push $gh/sites.git HEAD:main" 'git push git@github.com:khelias/sites.git main' \
    "git push ssh://git@github.com/khelias/sites HEAD:refs/heads/main" "git push file://$sites HEAD:main" "git push $sites HEAD:main" \
    'git push ../sites HEAD:main' "git push '../sites/.git' HEAD:main" "git push $gh/sites.git" "git push $gh/sites.git --all" \
    "git push https://GitHub.com/khelias/Sites.git main" 'git push ssh://git@ssh.github.com:443/khelias/sites.git HEAD:main' \
    'git push https://github.com:443/khelias/sites HEAD:main' "git push https://u:p${at}www.github.com/khelias/sites.git HEAD:main" \
    'git push git@github.com:/khelias/sites.git HEAD:main' "git push $gh/sites.git :" "git push $gh/sites.git// HEAD:main"
no "changes a remote" "$homelab" "git remote add x $gh/sites.git && git push x HEAD:main" "git remote set-url origin $gh/sites.git; git push" \
    "git config remote.x.url $gh/sites.git; git push x HEAD:main" "git config url.$gh/sites.insteadOf x && git push x HEAD:main" \
    "git remote -v add x $gh/sites.git; git push x HEAD:main" 'git config branch.main.remote other && git push' \
    'git config --unset remote.q.pushurl; git push q HEAD:main' 'git config --rem branch.feat && git push' 'git remote rm x; git push' "git remote 2>/dev/null add x $gh/sites.git; git push x HEAD:main"
no "is a pattern" "$homelab" 'git push ../s* HEAD:main' 'git push ../{sites,} HEAD:main'
ok "$homelab" 'git remote -v && git push' 'git -C /tmp add f && git remote -v && git push origin feat' 'git config --get remote.origin.url && git push' 'git config remote.origin.url 2>/dev/null; git push' \
    "git remote add x $gh/sites.git"
no "repos/zoo" "$homelab" "git push $gh/zoo.git HEAD:main"
git -C "$sites" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
no "would move trunk in repos/sites" "$homelab" "git push $gh/sites.git HEAD:trunk"
git -C "$sites" symbolic-ref -d refs/remotes/origin/HEAD
no "repos/sites" "$tmp/scratch" "git push $gh/sites.git HEAD:main" "git push $sites main"
no "--rep" "$homelab" "git push --repo=$gh/sites.git HEAD:main" "git push --repo $gh/sites.git" 'git push --rep=origin'
no "publishes a release" "$homelab" "git push $gh/ui.git v1.0.0"
no "a tag push in repos/ui" "$homelab" "git push $gh/ui.git --tags"
no "would delete main in repos/sites" "$tmp/scratch" "git push $gh/sites.git :main"
ok "$homelab" 'git push origin some-branch' 'git push origin main' 'git push' "git push $gh/sites.git HEAD:feat" \
    'git push https://github.com/someone/else.git HEAD:main' "git push $tmp/scratch HEAD:main" 'git push nosuch HEAD:main'
ok "$tmp/scratch" 'git push origin main' "git push $tmp/other main"
ok "$ws" 'git push' "git push $gh/khe-workspace.git main"
no "repos/sites" "$sites" 'git push /tmp/nowhere HEAD:main' 'git push origin :'

# Pushes that config sends elsewhere. Each clone starts clean on feat.
# conf <origin> <key> <value>...: sets c to a clone with that config.
# The gate names such a clone by its first listed remote in the alphabet, so the
# other repo of a case sorts after its origin.
n=0
conf() {
    n=$((n + 1)) c="$tmp/c$n"
    new "$c" "$1"; shift
    git -C "$c" switch -q -c feat
    while [[ $# -gt 0 ]]; do git -C "$c" config --add "$1" "$2"; shift 2; done
}
conf "$gh/sites.git"
ok "$c" 'git push -u origin feat' 'git push' 'git push origin HEAD'
conf "$gh/sites.git" remote.origin.push HEAD:refs/heads/main
no "repos/sites" "$c" 'git push' 'git push origin' 'git push -q'
conf "$gh/sites.git" remote.origin.push refs/heads/feat:refs/heads/main
no "repos/sites" "$c" 'git push origin feat'
conf "$gh/homelab.git" remote.origin.push +refs/heads/feat:refs/heads/feat
no "force push" "$c" 'git push' 'git push origin feat'
conf "$gh/homelab.git" remote.origin.mirror true
no "mirror" "$c" 'git push'
conf "$gh/sites.git" remote.origin.push 'refs/heads/*:refs/heads/*'
no "wildcard" "$c" 'git push'
conf "$gh/sites.git" remote.origin.push :
no "the refspec ':'" "$c" 'git push' 'git push origin'
conf "$gh/sites.git" push.default matching
no "matching" "$c" 'git push'
ok "$c" 'git push origin feat'
conf "$gh/homelab.git" push.default matching
ok "$c" 'git push'
conf "$gh/sites.git" push.default upstream branch.feat.remote origin branch.feat.merge refs/heads/main
no "repos/sites" "$c" 'git push' 'git push origin feat' 'git push origin HEAD'
conf "$gh/sites.git" push.default tracking branch.feat.remote origin branch.feat.merge refs/heads/main
no "repos/sites" "$c" 'git push'
conf "$gh/sites.git" branch.feat.remote origin branch.feat.merge refs/heads/main
ok "$c" 'git push origin feat'
conf "$gh/homelab.git" "url.$gh/sites.insteadOf" x
no "repos/sites" "$c" 'git push x HEAD:main'
conf "$gh/homelab.git" "url.$gh/.pushInsteadOf" zz:
no "repos/sites" "$c" 'git push zz:sites HEAD:main'
conf "$gh/homelab.git" remote.other.url "$gh/sites.git"
no "repos/sites" "$c" 'git push other HEAD:main'
conf "$gh/homelab.git" remote.origin.pushurl "$gh/homelab.git" remote.origin.pushurl "$gh/sites.git"
no "repos/sites" "$c" 'git push origin HEAD:main'
for key in branch.feat.pushRemote remote.pushDefault branch.feat.remote; do
    conf "$gh/homelab.git" remote.other.url "$gh/zoo.git" remote.other.push HEAD:main "$key" other
    no "repos/zoo" "$c" 'git push'
done
conf "$gh/homelab.git" branch.main.pushRemote "$gh/zoo.git"
git -C "$c" switch -q main
no "repos/zoo" "$c" 'git push'
conf "$gh/homelab.git" branch.main.remote other remote.other.url "$gh/zoo.git"
no "repos/zoo" "$c" 'git switch main && git push' 'git switch --track other/main && git push'
ok "$c" 'git push' 'git switch main && git push origin main'
conf "$gh/homelab.git" branch.main.remote other remote.other.url "$gh/homelab.git" remote.other.mirror true
no "mirror" "$c" 'git switch main && git push'
conf "" remote.only.url "$gh/zoo.git" remote.only.push HEAD:main
no "repos/zoo" "$c" 'git push'
conf "$gh/ui.git" push.followTags true
no "a tag push in repos/ui" "$c" 'git push origin feat'
conf "$gh/homelab.git" push.followTags true
ok "$c" 'git push origin feat'

# GitHub writes.
r=repos/khelias/sites
no "gh api" "$ws" "gh api -X PUT $r/pulls/1/merge" "gh api -X put $r/pulls/1/merge" "gh api --method=PATCH $r/git/refs/heads/main -f sha=x" \
    "gh api $r/statuses/abc -f state=success" "gh api $r/statuses/abc --raw-field state=success" "gh api -XDELETE $r/rulesets/1" \
    "gh api -X=DELETE $r/rulesets/1" "gh api $r/x --input -" "gh api $r/x --input=b.json" "gh api $r/x -Fa=1" "gh api -iXPUT $r/x" "gh api -if a=1 $r/x" \
    "gh api \"-X\" 'DELETE' $r/x" "gh api -X GET -X POST $r/x" "gh api -X \"\$m\" $r/x" "gh api --method DELETE $r/x" "timeout 9 gh api -X POST $r/x" \
    "cd /tmp && gh api -X POST $r/x" "echo \$(gh api -X POST $r/x)" "/opt/homebrew/bin/gh api -X POST $r/x" "gh api $r/x \\
  -X POST" "gh api graphql -f query='mutation { x }'" "gh api graphql -f query='
  mutation(\$a: ID!) { x }'" 'gh api graphql -F query=@q.graphql' 'gh api graphql --input q.json' \
    'gh api graphql -f query="$Q"' 'gh api graphql -f query="$(cat q.graphql)"' 'gh api graphql -f "query=$Q"' 'gh api graphql -f query=$Q' 'gh api graphql -f query="$Q { x }"' 'gh api -X POST graphql -F "query= $Q"' \
    "gh api graphql -f query='query { a } mutation { b }'" "gh api graphql -f query='mutation,{ b }'" 'gh api graphql -f "$Q"' 'gh api graphql $ARGS' 'gh api graphql "$@"' "gh api --jq= -XDELETE $r/x" \
    "gh 2>/dev/null api -X DELETE $r" "gh >/dev/null api -X PUT $r/pulls/1/merge" "gh \$R api -X DELETE $r" "gh api $r \$OPTS" "gh>/dev/null api -X DELETE $r"
no "gh pr merge --admin" "$ws" 'gh pr merge 3 --admin' 'gh -R khelias/x pr merge --merge --admin 3' 'gh pr merge 3 "--admin"' 'cd /tmp; gh pr merge --admin=true' \
    'gh $R pr merge 5 --admin' 'gh "$R" pr merge 5 --admin' 'gh ${R:+-R $R} pr merge 5 --admin' 'gh 2>/dev/null pr merge 5 --admin' \
    'env -C /src/gh gh pr merge 5 --admin' 'gh pr --body x merge --admin 3' 'gh pr --admin --squash merge 5 --body x' 'gh pr merge 5 >"&" --admin' 'sudo -u gh gh pr merge 5 --admin'
ok "$ws" "gh api $r" "gh api -X GET search/issues -f q=x" "gh api --method get search/issues -f q=x" "gh api -XGET search/issues -fq=x" \
    "gh api graphql -f query='query { viewer { login } }'" "gh api graphql -f query='query(\$l: String!) { user(login: \$l) { login } }' -f l=x -F n=5" \
    "gh api $r --jq .name" "gh api --paginate \"$r/issues?state=open\" -q '.[] | .title'" "gh api -H 'Accept: application/json' $r" \
    "gh api -i $r" "gh api -X HEAD $r" "gh api $r --jq '.x' | jq -f prog.jq" "grep -rn 'gh api -X POST' docs" "gh api graphql -f query='{ viewer { login } }'; grep -n mutation docs/x" \
    'gh pr merge 5 --squash --subject "--admin off"' "gh pr create --title 'gh pr merge --admin is refused' --body-file b.md" "gh issue create --body 'gh api -X POST x'"
no "gh release delete" "$ws" 'gh release delete v1 -y' 'gh -R khelias/ui release delete-asset v1 a.zip' 'gh release -R khelias/ui delete v1' 'gh release 2>/dev/null delete v1'
no "gh repo" "$ws" 'gh repo delete khelias/sites --yes' 'gh repo archive khelias/sites' 'gh repo rename x' \
    'gh repo edit khelias/sites --visibility private' 'gh repo edit --visibility=public --accept-visibility-change-consequences' 'gh repo edit --default-branch x'
no "gh alias" "$ws" "gh alias set m 'pr merge --admin'" 'gh alias import x.yml'
no "gh repo sync" "$ws" 'gh repo sync khelias/sites --force'
no "gh secret" "$ws" 'gh secret set X' 'gh secret set X -R khelias/sites --body y' 'gh secret delete X' 'gh secret remove X' 'gh secret --env prod set Y'
no "gh variable" "$ws" 'gh variable set X --body y' 'gh variable delete X' 'gh variable remove X'
ok "$ws" 'gh pr merge 3 --auto --merge' 'gh release view v1 -R khelias/ui' 'gh release create v0.1.0 --verify-tag --generate-notes' 'gh secret list' \
    'gh repo edit khelias/sites --description "The site" --add-topic a' 'gh repo view khelias/sites' 'gh variable list' 'gh run rerun 5' \
    'gh alias list' 'gh $R pr view 5' "gh api graphql -f query='{ search(query:\"mutation\") { x } }'" 'gh api "$url"' 'gh $R pr merge 5 --auto --merge' "gh api graphql -f query='query(\$o: String!) { x }' -f o=\"\$O\"" "gh api \"$r/\$N\"" 'gh repo sync' 'gh workflow run ci.yml -f x=y' 'gh issue view 5 --comments'

# Attributes cannot hide a file from the personal-data scan. The address is
# put together here, so this file does not hold one.
printf -v pii 'contact: jaan.tamm%s' '@mail.ee'
commit='KHE_REVIEW_SKIP=test git commit -m x'
scan="$ws/repos/scan"
printf '*.yaml -diff\n*.yml binary\n' > "$scan/.gitattributes"
printf 'a\n' > "$scan/w.yaml"
git -C "$scan" add .gitattributes w.yaml && git -C "$scan" commit -q -m attributes
printf '%s\n' "$pii" > "$scan/u.yaml"
no "u.yaml line 1: email" "$scan" "$commit"
git -C "$scan" add u.yaml
no "u.yaml line 1: email" "$scan" "$commit"
git -C "$scan" rm -q --cached u.yaml && mv "$scan/u.yaml" "$scan/u.yml"
no "u.yml line 1: email" "$scan" "$commit"
rm "$scan/u.yml"
printf '%s\n' "$pii" >> "$scan/w.yaml"
no "w.yaml line 2: email" "$scan" "$commit"
git -C "$scan" config core.bigFileThreshold 1
no "w.yaml line 2: email" "$scan" "$commit"
git -C "$scan" config --unset core.bigFileThreshold
printf '*.yaml -diff\n' > "$tmp/attributes"
rm "$scan/.gitattributes"
git -C "$scan" config core.attributesFile "$tmp/attributes"
no "w.yaml line 2: email" "$scan" "$commit"
git -C "$scan" config --unset core.attributesFile
git -C "$scan" checkout -q -- .
mkdir -p "$scan/.git/info"; printf '*.yaml -diff\n' > "$scan/.git/info/attributes"
no "info/attributes" "$scan" "$commit"
rm "$scan/.git/info/attributes"
printf '\211PNG\r\n\032\n\0\0\0\r%s\n' "$pii" > "$scan/a.png"
ok "$scan" "$commit"
rm "$scan/a.png"
# Nor can they show git less than the commit holds: UTF-16 text is stored as
# UTF-8, and a bare diff attribute calls a file with a NUL text.
printf '*.txt working-tree-encoding=UTF-16\n*.dump diff\n' > "$scan/.gitattributes"
printf '%s\n' "$pii" | iconv -f UTF-8 -t UTF-16 > "$scan/n.txt"
no "n.txt line 1: email" "$scan" "$commit"
git -C "$scan" add n.txt
no "n.txt line 1: email" "$scan" "$commit"
git -C "$scan" reset -q
git -C "$scan" config core.bigFileThreshold 1
no "n.txt line 1: email" "$scan" "$commit"
git -C "$scan" config --unset core.bigFileThreshold
rm "$scan/n.txt"
printf '\0\n%s\n' "$pii" > "$scan/n.dump"
no "n.dump line 2: email" "$scan" "$commit"
rm "$scan/n.dump"
printf '*.py -diff\n' > "$scan/.gitattributes"
seq 1 300 | sed 's/^/x = /' > "$scan/a.py"
no "may add 301 code lines" "$scan" "$commit"
git -C "$scan" add a.py
no "may add 301 code lines" "$scan" "$commit"

[[ $fails -eq 0 ]] || { echo "$fails failed"; exit 1; }
echo "all passed"
