#!/usr/bin/env bash
# PreToolUse hook: before Claude runs `git commit` in the workspace root or one
# of the workspace repos, require a /code-review in this session when the
# commit may include code (anything but md, txt, pdf and images), then scan
# what the commit adds for personal-data patterns (.claude/hooks/pii-rules.toml,
# skipped for repos marked `private: true` in repos/repos.yaml), then run that
# repo's `check:` command, on the nvm default Node when nvm is installed.
# Any of them failing blocks the commit (exit 2, output to stderr), as does a
# commit whose repo it cannot resolve or that is an unlisted repo inside the
# workspace. The review is a `Skill` call to code-review in a Claude Code
# transcript, or an `invoke_subagent` of code-reviewer in an Antigravity one
# (.agents/hooks/commit-gate-adapter.sh calls this script); prefixing the
# commit with KHE_REVIEW_SKIP="<reason>" skips only that check. A code commit
# that may add more than 200 code lines (lock files left out) also needs a
# reviewed plan in the session: a tool call naming plans/<name>.md whose file
# in repos/khe-meta has a **Plan review:** count; KHE_PLAN_SKIP="<reason>"
# skips only that rule, and a repo marked `plan_gate: false` is not sized.
# With `cards: true` in repos/repos.yaml a code commit also needs a work card
# (scripts/cards.py) that this session started and that is marked running for
# the repo on this machine; KHE_CARD_SKIP="<reason>" skips only that rule.
# A commit that may add Estonian text people read (estonian-lines.awk beside
# this script finds it), in every repo, needs the eesti-keel skill used in the
# session; KHE_ESTONIAN_SKIP="<reason>" skips only that rule.
# A file over 10 MB is refused in every repo, since history keeps it for good;
# KHE_SIZE_SKIP="<reason>" skips only that rule. Any call that skips git hooks
# (--no-verify or -n on commit, --no-verify on push, a core.hooksPath
# override) is refused first, by hook-bypass.awk beside this
# script, which lists the forms it reads; a git commit or push it finds that
# this script cannot place is refused too. That awk also refuses what would
# commit, push or write to GitHub by another route: an alias or GIT_CONFIG_* in
# the call, send-pack, commit-tree and subtree push, a git config write that
# moves a push, and `gh` writes that stay with the operator (gh api, secrets, a
# repo's deletion or visibility, gh pr merge --admin).
# In a repo marked
# `pr: true` it first refuses a commit on the default branch or a detached
# HEAD, since agent work reaches main there through a pull request (estate
# ADR-023); KHE_PR_SKIP="<reason>" skips only that rule, and both skips may
# prefix one commit. It also refuses `git add -A/./-u` and `git commit -a`
# in any call, and the pushes estate ADR-023 keeps from the agent: any force
# push, a push to the default branch of a `pr: true` repo, a release tag push
# (`release_tag:` in repos.yaml), by the rules of every listed repo the push
# reaches, whatever URL, path or config names it, plus a push that
# could run a command of its choosing, since agent-vm allows pushes without a
# prompt. Other Bash calls pass through untouched, so a passing commit costs
# no tokens. The hook is registered with onFailure "block", so an error in
# this script, a missing jq or a payload without a command blocks every Bash
# call: it runs under macOS /bin/bash 3.2 and bash 5 on agent-vm.
set -uo pipefail

input="$(cat)"
command -v jq >/dev/null 2>&1 || { echo "commit-gate: jq is required; call blocked." >&2; exit 2; }
cmd="$(jq -er '.tool_input.command | select(type == "string" and length > 0)' <<<"$input" 2>/dev/null)" ||
    { echo "commit-gate: the hook payload has no readable command; call blocked." >&2; exit 2; }
cwd="$(jq -r '.cwd // empty' <<<"$input")"
root="${CLAUDE_PROJECT_DIR:-$cwd}"
# A value stops at ; so a match stays inside one command of $scan.
git_core='git(([[:space:]]+(-[Cc][[:space:]]+[^[:space:];]+|-[A-Za-z]|--[A-Za-z][-A-Za-z]*(=[^[:space:];]+)?))*)[[:space:]]+'
git_re="(^|[;&|(\`[:space:]/])${git_core}"

action=commit
fail() { echo "commit-gate: $1; $action blocked." >&2; exit 2; }

# hook-bypass.awk reads $cmd as the shell would, on every call since `g\it`
# or `"g"it` runs git too. It refuses a hook bypass, names each git commit and
# push, and prints $scan, the one line every rule below matches against: words
# unquoted as the shell reads them, each command ended by ;, heredoc bodies and
# comments dropped, and a quoted part holding a space or operator turned into Q,
# so a message or PR body that mentions a git command neither triggers nor
# blocks anything. When the awk cannot run (missing or failing), $scan is the
# raw command and a call that may commit, push, set git config or run gh is
# blocked.
bypass_awk="${BASH_SOURCE[0]%/*}/hook-bypass.awk"
runs_commit=0 runs_push=0 reroutes= scan=
if ! awk_out="$(awk -f "$bypass_awk" <<<"$cmd" 2>/dev/null)"; then
    scan="${cmd//$'\n'/;}"
    unread_re="${git_re}(commit|push|config|send-pack|http-push|commit-tree)([[:space:]]|;|\$)|(^|[;&|(\`[:space:]/])gh[[:space:]]"
    [[ "$scan" =~ $unread_re ]] &&
        fail "$bypass_awk is missing or failing, so a hook bypass cannot be checked"
else
    while IFS= read -r line; do
        case "$line" in
            "bypass "*)
                echo "commit-gate: ${line#bypass }; blocked. Fix what the hook reports instead." >&2
                exit 2
                ;;
            "refuse "*)
                echo "commit-gate: ${line#refuse }; blocked." >&2
                exit 2
                ;;
            "nested "*)
                action="${line#nested }"
                fail "a git $action inside \$(...), backticks or <(...) runs in a subshell the gate cannot tie to a repo. Run it as a command of its own"
                ;;
            commit) runs_commit=$((runs_commit + 1)) ;;
            push) runs_push=$((runs_push + 1)) ;;
            reroute) reroutes=1 ;;
            "scan "*) scan="${line#scan }" ;;
        esac
    done <<<"$awk_out"
fi
# Refuses unless $scan matches $1 at least $2 times, once per git $3 the awk
# found: one written in a form the regexes do not read would go unchecked.
placed() {
    local rest="$scan" n=0 m
    while [[ $n -lt $2 && "$rest" =~ $1 ]]; do
        m="${BASH_REMATCH[0]}"
        n=$((n + 1))
        rest="${rest#*"$m"}"
    done
    [[ $n -ge $2 ]] && return
    action="$3"
    fail "a git $3 in this call cannot be read: an option before '$3' is not one the gate reads. Write it as 'git [-C <dir>] $3'"
}

# Parallel sessions share each repo's working tree, so staging everything
# sweeps another session's files into this commit. Stage by path.
sweep_add="${git_re}(add|stage)[[:space:]]([^;&|]*[[:space:]])?(-[A-Za-z]*[Au][A-Za-z]*|--all|--update|\.|:/|\"\.\"|'\.')([[:space:]]|;|\$)"
sweep_commit="${git_re}commit[[:space:]]([^;&|]*[[:space:]])?(-[A-Za-z]*a[A-Za-z]*|--all)([[:space:]]|;|\$)"
if [[ "$scan" =~ $sweep_add || "$scan" =~ $sweep_commit ]]; then
    echo "commit-gate: 'git add -A/./-u' and 'git commit -a' stage files other sessions may be editing; blocked. Stage the files you changed by path." >&2
    exit 2
fi

# git@host:owner/repo, ssh://git@host:22/owner/repo.git and https://host/owner/repo
# all become host/owner/repo, and GitHub's other host names become github.com.
# Takes the URL in lower case.
norm_url() {
    local u="$1"
    while [[ "$u" == */ ]]; do u="${u%/}"; done
    u="${u%.git}"
    [[ "$u" =~ ^([^/]*://[^/:]*(:[^/@]*@[^/:]*)?):[0-9]+(/.*)$ ]] && u="${BASH_REMATCH[1]}${BASH_REMATCH[3]}"
    u="${u#*://}"; u="${u#*@}"; u="${u/://}"
    while [[ "$u" == *//* ]]; do u="${u/\/\///}"; done
    case "$u" in ssh.github.com/* | www.github.com/*) u="${u#*.}" ;; esac
    printf '%s' "$u"
}

unquote() { local v="$1"; v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"; printf '%s' "$v"; }

# Sets root_common, the root's git common dir, and ws, the directories whose
# repos/ holds the workspace's clones.
root_common= ws=()
workspace() {
    [[ ${#ws[@]} -eq 0 ]] || return 0
    root_common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    # A desktop worktree of the root has no clones in its repos/, so a repo
    # worktree made from it keeps its common dir in the main checkout's repos/.
    ws=("$(cd "$root" 2>/dev/null && pwd -P || printf '%s' "$root")")
    [[ "$root_common" != */.git || "${root_common%/.git}" == "${ws[0]}" ]] || ws+=("${root_common%/.git}")
}

# Name the repo whose common dir is $1, only if repos.yaml lists it.
by_common() {
    local w n
    [[ -n "$root_common" && "$1" == "$root_common" ]] && { printf 'khe'; return; }
    for w in "${ws[@]}"; do
        n="${1#"$w"/repos/}"; n="${n%/.git}"
        [[ "$1" == "$w/repos/$n/.git" && "$n" != */* ]] || continue
        awk -v want="$n" '/^[[:space:]]*- name:/ { sub(/.*name:[[:space:]]*/, ""); if ($0 == want) f = 1 }
            END { exit !f }' "$root/repos/repos.yaml" 2>/dev/null && printf '%s' "$n"
        return
    done
}
by_url() {
    local want n yurl
    want="$(norm_url "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')")"
    while IFS=$'\t' read -r n yurl; do
        [[ "$(norm_url "$yurl")" == "$want" ]] && { printf '%s' "$n"; return; }
    done < <(awk '
        /^[[:space:]]*- name:/ { sub(/.*name:[[:space:]]*/, ""); cur = $0; next }
        /^[[:space:]]*url:/ { sub(/^[^:]*:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print cur "\t" tolower($0) }
    ' "$root/repos/repos.yaml" 2>/dev/null)
}
# Name the repo that the remote URL or path $1 reaches from the repo at $2.
by_remote() {
    local u="${1#file://}" p r
    # git takes a relative path, typed or in a remote, from the repo's top.
    p="$(resolve "$u" "$2")"
    if [[ -d "$p" ]]; then
        r="$(git -C "$p" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && by_common "$r"
    else
        by_url "$u"
    fi
}
# The value of key $1 for the repo $name in repos.yaml.
yaml_key() {
    awk -v want="$name" -v key="$1" '
        /^[[:space:]]*- name:/ { sub(/.*name:[[:space:]]*/, ""); cur = $0; next }
        $0 ~ "^[[:space:]]*" key ":" && cur == want { sub(/^[^:]*:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit }
    ' "$root/repos/repos.yaml" 2>/dev/null
}
# Sets label from name, and default to the remote's default branch as the first
# clone in $@ knows it, or nothing.
describe() {
    local d
    label="repos/$name" default=
    [[ "$name" == khe ]] && label="the workspace root"
    for d in "$@"; do
        default="$(git -C "$d" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" && break
    done
    default="${default#origin/}"
}

# Sets common, top, branch, name, label and default for the repo at $1.
# Returns 1 for a repo outside the workspace, which no rule here covers.
repo_of() {
    local dir="$1" u w
    # A worktree's common dir is still repos/<name>/.git, which names the repo;
    # the root repo's common dir is the same from any of its worktrees.
    # A directory the hook cannot resolve (a shell variable, a path that does not
    # exist, a cd it cannot follow) must not pass unchecked.
    common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" &&
        top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" ||
        fail "cannot tell which repo '$dir' is. Run one repo per command, as 'git -C <absolute path> $action'"
    branch="$(git -C "$top" symbolic-ref -q --short HEAD)"
    workspace
    name="$(by_common "$common")"
    # A clone elsewhere is still that repo if a remote is its URL or its checkout.
    if [[ -z "$name" ]]; then
        while read -r u; do
            name="$(by_remote "$u" "$top")"
            [[ -n "$name" ]] && break
        done < <(git -C "$top" remote -v 2>/dev/null | awk '{ print $2 }' | sort -u)
    fi
    # Anything else inside the workspace (a nested repo, one missing from
    # repos.yaml) fails closed; repos elsewhere, such as scratch repos, pass.
    if [[ -z "$name" ]]; then
        for w in "${ws[@]}"; do
            [[ "$top/" == "$w/"* || "$common" == "$w/"* ]] &&
                fail "'$top' is inside the workspace but is neither the root nor a repo listed in repos/repos.yaml"
        done
        return 1
    fi
    describe "$top"
}

# Prints the absolute directory $1 names from $2, or ? when only the shell
# knows it: a variable, substitution or pattern, or a relative path from ?.
resolve() {
    local d
    d="$(unquote "$1")"
    [[ "$d" == "~" || "$d" == "~/"* ]] && d="$HOME${d#"~"}"
    if [[ "$d" == *[\$\`\*\?\[\{]* || ( "$d" != /* && "$2" == '?' ) ]]; then
        printf '?'
        return
    fi
    [[ "$d" = /* ]] || d="$2/$d"
    printf '%s' "$d"
}
# main is the fallback for a clone whose origin/HEAD is not set.
is_default() { [[ "$1" == main || ( -n "$default" && "$1" == "$default" ) ]]; }

# Applies one cd, pushd or popd from $scan to dir, old (OLDPWD) and stk, the
# directory stack this call built, top first, each entry ended by a newline.
# A form it does not follow leaves dir unknown (?).
move() {
    local c="$1" new
    shift
    while [[ $# -gt 0 && "$1" == -[A-Za-z@-]* ]]; do
        [[ "$1" == -- ]] && { shift; break; }
        [[ "$1" =~ ^-[LPe@q]+$ ]] || { dir='?'; return; }
        shift
    done
    if [[ $# -gt 1 || "${1-}" == [+-][0-9]* ]]; then dir='?'; return; fi
    case "$c:$#" in
        cd:0) new="$HOME" ;;
        cd:1) if [[ "$1" == - ]]; then new="$old"; else new="$(resolve "$1" "$dir")"; fi ;;
        pushd:1)
            if [[ "$1" == - ]]; then new="$old"; else new="$(resolve "$1" "$dir")"; fi
            stk="$dir"$'\n'"$stk"
            ;;
        pushd:0 | popd:0)
            if [[ -z "$stk" ]]; then
                new='?'
            else
                new="${stk%%$'\n'*}" stk="${stk#*$'\n'}"
                [[ "$c" == pushd ]] && stk="$dir"$'\n'"$stk"
            fi
            ;;
        *) new='?' ;;
    esac
    old="$dir" dir="$new"
}

# Each match's directory: its `git -C <dir>` from where the cds, pushds and
# popds before it on $scan leave it, starting at cwd, within the ( and (?
# scopes and the ? hook-bypass.awk marks. One in an unknown directory is refused. A
# command may run git in several repos; each one is checked. args gets each
# match's arguments.
walk() {
    local re="$1" rest="$scan" seg m flags d n=0 dir="$cwd" old='?' stk= w
    local sk=() sd=() so=() ss=()
    dirs=() args=() gflags=()
    while [[ -n "$rest" ]]; do
        seg="${rest%%;*}"
        rest="${rest#"$seg"}"
        rest="${rest#;}"
        case "$seg" in
            "(" | "(?")
                sk[n]="$seg" sd[n]="$dir" so[n]="$old" ss[n]="$stk"
                n=$((n + 1))
                ;;
            ")")
                [[ $n -gt 0 ]] || continue
                n=$((n - 1))
                if [[ "${sk[n]}" == "(" ]]; then
                    dir="${sd[n]}" old="${so[n]}" stk="${ss[n]}"
                elif [[ "$dir|$old|$stk" != "${sd[n]}|${so[n]}|${ss[n]}" ]]; then
                    dir='?' old='?' stk=
                fi
                ;;
            "?") dir='?' old='?' stk= ;;
            cd | "cd "* | pushd | "pushd "* | popd | "popd "*)
                read -r -a w <<<"$seg"
                move "${w[@]}"
                ;;
            *)
                while [[ "$seg" =~ $re ]]; do
                    m="${BASH_REMATCH[0]}" flags="${BASH_REMATCH[2]}"
                    gflags+=("$flags")
                    d="$dir"
                    # git applies each -C relative to the one before it.
                    while [[ "$flags" =~ -C[[:space:]]+([^[:space:]]+) ]]; do
                        d="$(resolve "${BASH_REMATCH[1]}" "$d")"
                        flags="${flags#*"${BASH_REMATCH[0]}"}"
                    done
                    [[ "$d" == '?' ]] &&
                        fail "cannot tell which directory this git $action runs in: a cd, pushd, popd or function definition before it may not run, runs elsewhere or names a variable or pattern. Put the cd first in the call, or write 'git -C <absolute path> $action'"
                    dirs+=("$d")
                    seg="${seg#*"$m"}"
                    args+=("$seg")
                done
                ;;
        esac
    done
}

# Estate ADR-023: the agent pushes its own work, inside an envelope enforced
# here. Branch rules stop a force push to a public default branch anyway; this
# also covers private repos and branches, and says why before GitHub does.
refuse() { action="${2:-push}"; fail "$1. Estate ADR-023 keeps this with the operator: hand the command over"; }
switch_re="${git_re}(switch|checkout)([[:space:]]|;|\$)"
gitdir_env_re='(^|[;&|([:space:]])GIT_(DIR|WORK_TREE|COMMON_DIR|INDEX_FILE)='
# A push may only run git's own transport: these hand it a command to run,
# locally or on the remote's host.
push_env_re='(^|[;&|([:space:]])(GIT_(SSH[A-Z_]*|ASKPASS|PROXY_COMMAND|EXEC_PATH|CONFIG_[A-Z0-9_]*)|SSH_ASKPASS)='
# A long option whose value is a separate word (`--namespace n`) is not read
# by git_core, so the push would go unseen; this finds any git call with
# options before a `push`, and each must also match push_re.
loose_push_re="(^|[;&|(\`[:space:]/])git([[:space:]]+-[^[:space:];&|]*([[:space:]]+[^-[:space:];&|][^[:space:];&|]*)?)+[[:space:]]+push([[:space:]]|;|\$)"
# git takes any unique prefix of a long option, so these match by prefix.
push_check() {
    local t remote= skip= all= tags= del= ref own names named mode remotes
    local refs=() toks=()
    local g="$3"
    while [[ "$g" =~ -C[[:space:]]+[^[:space:]]+ ]]; do g="${g/"${BASH_REMATCH[0]}"/}"; done
    [[ "$g" =~ [^[:space:]] ]] &&
        refuse "a push may carry only -C before 'push': '${g#"${g%%[![:space:]]*}"}' can change its repo, what it pushes or a command it runs"
    read -r -a toks <<<"$2"
    for t in ${toks[@]+"${toks[@]}"}; do
        # The shell drops quotes and backslashes inside a word before git sees it.
        t="${t//\\/}"; t="${t//\"/}"; t="${t//\'/}"
        if [[ -n "$skip" ]]; then skip=; continue; fi
        [[ "$t" == *[\$\`]* ]] && refuse "'$t' comes from a variable, so the push cannot be checked; write it out"
        case "$t" in
            --forc* | --mi*) refuse "'$t' rewrites the remote" ;;
            --al* | --br*) all="'--all'" ;;
            --ta* | --fol*) tags=1 ;;
            --de*) del=1 ;;
            --pr*) refuse "'$t' deletes remote branches that are gone locally" ;;
            --rece* | --e*) refuse "'$t' runs a command of its choosing on the remote's host" ;;
            --rep*) refuse "'$t' names the repo in a second place; write it as the first word after 'push'" ;;
            --push-option | -o) skip=1 ;;
            --* | -o*) ;;
            -*f*) refuse "'$t' is a force push" ;;
            -*d*) del=1 ;;
            -*) ;;
            +*) refuse "'$t' is a force push of that ref" ;;
            # A redirection is not an argument; one with its target apart
            # takes the next word too.
            [0-9]*[\<\>]* | [\<\>\&]*) [[ "$t" == *[\<\>\|\&] ]] && skip=1 ;;
            *)
                t="${t%%[<>]*}"
                if [[ -z "$remote" ]]; then remote="$t"; else refs+=("$t"); fi
                ;;
        esac
    done
    [[ "$remote" == *[\*\?\[\{]* ]] && refuse "'$remote' is a pattern, so the repo it names cannot be read; write it out"
    repo_of "$1" || name=
    own="$name" names="$name" named="$remote"

    # Where it goes, as git resolves it: a remote or push refspec in the config
    # can send a push that names neither to another repo or to main.
    cfg() { git -C "$top" config "$@" 2>/dev/null; }
    [[ -n "$remote" ]] ||
        remote="$(cfg "branch.$branch.pushRemote" || cfg remote.pushDefault || cfg "branch.$branch.remote" || git -C "$top" remote)"
    [[ -n "$remote" && "$remote" != *$'\n'* ]] || remote=origin
    remotes="$remote"
    # After a switch in the same call it may be any branch's remote.
    [[ -n "$named" || ! "$scan" =~ $switch_re ]] ||
        remotes="$({ cfg --get-regexp '^branch\..*\.(pushremote|remote)$' | cut -d ' ' -f 2-; git -C "$top" remote; printf '%s\n' "$remote"; } | sort -u)"
    while read -r t; do
        t="$(by_remote "$t" "$top")"
        [[ -z "$t" || " $names " == *" $t "* ]] || names="$names $t"
    # An address is read as a remote of its own, so that git applies insteadOf
    # and pushInsteadOf to it.
    done < <(while read -r t; do
        git -C "$top" remote get-url --push --all "$t" 2>/dev/null ||
            git -C "$top" -c remote.khe-gate.url="$t" remote -v 2>/dev/null | sed -n 's/^khe-gate[[:space:]]\(.*\) (push)$/\1/p'
    done <<<"$remotes")

    [[ "$(cfg --type=bool push.followTags)" == true ]] && tags=1
    while read -r t; do
        [[ "$(cfg --type=bool "remote.$t.mirror")" == true ]] &&
            refuse "remote.$t.mirror is set, so this push rewrites the remote"
        # git maps a ref without a destination through these too.
        while read -r ref; do
            [[ "$ref" == +* ]] && refuse "remote.$t.push holds '$ref', a force push"
            refs+=("$ref")
        done < <(cfg --get-all "remote.$t.push")
    done <<<"$remotes"
    mode="$(cfg push.default)"
    if [[ ${#refs[@]} -eq 0 ]]; then
        refs=(HEAD)
        [[ "$mode" == matching ]] && all="${all:-push.default=matching}"
    fi
    # A lone : pushes every branch the remote also has.
    [[ " ${refs[*]} " == *" : "* ]] && all="${all:-the refspec ':'}"
    if [[ "$mode" == upstream || "$mode" == tracking ]]; then
        for ref in "${refs[@]}"; do
            [[ "$ref" == *:* ]] && continue
            t="${ref#refs/heads/}"
            [[ "$t" == HEAD || "$t" == @ ]] && t="$branch"
            t="$(cfg "branch.$t.merge")" && refs+=("$ref:$t")
        done
    fi

    # The rules of the repo it runs in and of each listed repo it reaches.
    for name in $names; do
        [[ "$name" == "$own" ]] || describe "${ws[@]/%//repos/$name}"
        push_rules
    done
}

# The rules of the repo $name for the push that push_check has read.
push_rules() {
    local ref dst pr pattern
    # Private repos have no branch rules, so deleting main is stopped here.
    for ref in "${refs[@]}"; do
        [[ -n "$del" || "$ref" == :* ]] || continue
        dst="${ref#*:}"; dst="${dst#refs/}"; dst="${dst#heads/}"
        is_default "$dst" && refuse "this push would delete ${dst} in $label"
    done
    pr="$(yaml_key pr)"
    # release_tag in repos.yaml: a tag push matching it publishes a release.
    pattern="$(yaml_key release_tag)"
    if [[ "$pr" == "true" || -n "$pattern" ]]; then
        for ref in "${refs[@]}"; do
            [[ "$ref" == *'*'* ]] && refuse "the wildcard refspec '$ref' in $label can move its default branch or push a release tag"
        done
    fi
    if [[ -n "$pattern" ]]; then
        [[ -n "$tags" ]] && refuse "a tag push in $label can publish a release"
        for ref in "${refs[@]}"; do
            ref="${ref#*:}"; ref="${ref#refs/}"; ref="${ref#tags/}"
            # shellcheck disable=SC2053 # the pattern is a glob on purpose
            [[ "$ref" == $pattern ]] && refuse "pushing '$ref' in $label publishes a release"
        done
    fi
    [[ "$pr" == "true" ]] || return 0
    [[ -n "$all" ]] && refuse "$all in $label would push its default branch, which takes a pull request"
    for ref in "${refs[@]}"; do
        dst="${ref#*:}"
        if [[ "$dst" == HEAD || "$dst" == @ ]]; then
            # The branch is read before the command runs, so a switch in the
            # same call would leave it stale.
            [[ "$scan" =~ $switch_re ]] &&
                refuse "a push of HEAD in $label after a branch switch in the same call cannot be checked; name the branch"
            dst="$branch"
        fi
        dst="${dst#refs/}"; dst="${dst#heads/}"
        is_default "$dst" &&
            refuse "this push would move ${dst} in $label, which takes agent work through a pull request. Push a branch and open one"
    done
    return 0
}

push_re="${git_re}push([[:space:]]|;|\$)"
rest="$scan"
while [[ "$rest" =~ $loose_push_re ]]; do
    m="${BASH_REMATCH[0]}"
    [[ "$m" =~ $push_re ]] || refuse "the options between 'git' and 'push' cannot be read; write them as -C <dir> or cd there"
    rest="${rest#*"$m"}"
done
placed "$push_re" "$runs_push" push
if [[ "$scan" =~ $push_re ]]; then
    action=push
    [[ "$scan" =~ $gitdir_env_re ]] &&
        refuse "a push with GIT_DIR, GIT_WORK_TREE, GIT_COMMON_DIR or GIT_INDEX_FILE set cannot be tied to its repo"
    # The gate reads the config before the call changes it.
    [[ -n "$reroutes" ]] &&
        fail "a push in a call that changes a remote cannot be checked. Change the remote in a command of its own first, then push"
    [[ "$scan" =~ $push_env_re ]] &&
        refuse "a push with GIT_SSH*, an ASKPASS, GIT_PROXY_COMMAND, GIT_EXEC_PATH or GIT_CONFIG_* set can run a command of its choosing"
    walk "$push_re"
    i=0
    while [[ $i -lt ${#dirs[@]} ]]; do
        push_check "${dirs[$i]}" "${args[$i]}" "${gflags[$i]}"
        i=$((i + 1))
    done
    action=commit
fi

commit_re="${git_re}commit([[:space:]]|;|\$)"
placed "$commit_re" "$runs_commit" commit
[[ "$scan" =~ $commit_re ]] || exit 0

# The hook runs before the command, so a file force-added in the same call is
# still ignored and invisible to the scan below.
add_re="${git_re}add[[:space:]]([^;&|]*[[:space:]])?(-f|--force|-[A-Za-z]*f[A-Za-z]*)([[:space:]]|;|\$)"
[[ "$scan" =~ $add_re ]] &&
    fail "a same-call 'git add --force' cannot be scanned. Run the add as its own command first, then commit"

walk "$commit_re"
[[ "$scan" =~ $gitdir_env_re || "${gflags[*]}" =~ (--(git-dir|work-tree)|-c[[:space:]]+core\.worktree)([[:space:]=]|$) ]] &&
    fail "a commit with --git-dir, --work-tree, core.worktree, GIT_DIR, GIT_WORK_TREE, GIT_COMMON_DIR or GIT_INDEX_FILE cannot be tied to its repo. Write it as 'git -C <dir> commit'"

# A deliberate skip must prefix the commit itself, alone or beside the other
# skips in any order; on $scan a message or heredoc that mentions the
# variable cannot trigger it. An empty value, which $scan reads with its
# quotes dropped, does not skip. A skip covers every
# repo the call commits in.
review_skip= pr_skip= plan_skip= size_skip= card_skip= estonian_skip=
skip_re="(^|[;&|(])[[:space:]]*((KHE_[A-Z]+_SKIP=[^[:space:];&|]*[[:space:]]+)+)([^[:space:];&|]*/)?${git_core}commit([[:space:]]|;|\$)"
skip_set() {
    [[ "$1" =~ (^|[[:space:]])$2=[^[:space:]] ]]
}
rest="$scan"
while [[ "$rest" =~ $skip_re ]]; do
    m="${BASH_REMATCH[0]}" vars="${BASH_REMATCH[2]}"
    skip_set "$vars" KHE_REVIEW_SKIP && review_skip=1
    skip_set "$vars" KHE_PR_SKIP && pr_skip=1
    skip_set "$vars" KHE_PLAN_SKIP && plan_skip=1
    skip_set "$vars" KHE_SIZE_SKIP && size_skip=1
    skip_set "$vars" KHE_CARD_SKIP && card_skip=1
    skip_set "$vars" KHE_ESTONIAN_SKIP && estonian_skip=1
    rest="${rest#*"$m"}"
done
# The reason is read from $cmd, where its quotes are intact, but only as a
# command prefix; whether the skip applies was decided on $scan above.
reason_of() {
    local re="(^|[;&|(]|"$'\n'")[[:space:]]*(KHE_[A-Z]+_SKIP=(\"[^\"]*\"|'[^']*'|[^[:space:];&|]+)[[:space:]]+)*$1=(\"[^\"]*\"|'[^']*'|[^[:space:];&|]+)"
    [[ "$cmd" =~ $re ]] && unquote "${BASH_REMATCH[4]}"
}
pr_skipped=() plan_skipped=() size_skipped=() card_skipped=() card_unread=() card_unplaced=() estonian_skipped=()
transcript="$(jq -r '.transcript_path // empty' <<<"$input")"
review= plan= cards= cards_rc= estonian=
# The main transcript and its subagents' files, when the main one exists.
transcript_files=()
if [[ -n "$transcript" && -f "$transcript" ]]; then
    transcript_files=("$transcript")
    for f in "${transcript%.jsonl}"/subagents/*.jsonl; do
        [[ -f "$f" ]] && transcript_files+=("$f")
    done
fi

# Antigravity writes a tool call's string arguments JSON-encoded once more.
jq_decoded='def decoded: ([fromjson? | strings] + [.])[0];'

# Prints yes or no for a structured tool call in the transcript files that
# matches the jq filter $1 (given $2 as $want), or nothing when no line
# parses. Lines are parsed one by one because the last one may still be half
# written, and streamed with an early stop because a transcript can run to
# tens of megabytes. Only structured tool calls count, never text.
transcript_has() {
    [[ ${#transcript_files[@]} -gt 0 ]] || return 0
    jq -R -n -r --argjson want "$2" --arg cmd "$cmd" "$jq_decoded def hit: $1;"'
        label $out | foreach ((inputs | fromjson? | objects), "EOF") as $o ("none";
            if $o == "EOF" then . else "no" end;
            if $o == "EOF" then select(. != "none")
            elif ($o | hit) then ("yes", break $out)
            else empty end)' "${transcript_files[@]}" 2>/dev/null
}

# The review: a code-review Skill call in Claude Code, an invoke_subagent of
# code-reviewer in Antigravity.
review_state() {
    transcript_has '(.type == "assistant" and
        any(.message | objects | .content | arrays | .[] | objects;
            .type == "tool_use" and .name == "Skill" and
            (.input | objects | .skill | strings | test("(^|:)code-review$"))))
        or any(.tool_calls | arrays | .[] | objects;
            .name == "invoke_subagent" and
            (.args | objects | .TypeName | strings | decoded == "code-reviewer"))' null
}

# The eesti-keel skill: its Skill call in Claude Code, or a read of its file,
# which is how Antigravity uses a skill and what is left where a session does
# not list the root's skills.
estonian_state() {
    transcript_has 'any(((select(.type == "assistant") | .message | objects | .content | arrays | .[] | objects
                         | select(.type == "tool_use") | select(.name == "Skill" or .name == "Read") | .input | objects
                         | (.skill, .file_path)),
                        (.tool_calls | arrays | .[] | objects | select(.name == "view_file") | .args | objects | .AbsolutePath))
                       | strings | decoded;
                   test("(^|:)eesti-keel$|(^|[\\\\/])eesti-keel[\\\\/]+SKILL[.]md$"))' null
}

# A stop or a skip of the Estonian rule is one line outside git, read later to
# see whether the rule stops the right commits. It never blocks a commit.
estonian_log() {
    local d="${XDG_STATE_HOME:-$HOME/.local/state}/khe"
    { mkdir -p "$d" && printf '%s\t%s\t%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$1" "$label" "$2" >> "$d/estonian-gate.log"; } 2>/dev/null
    return 0
}

# A reviewed plan: a tool call naming plans/<name>.md, in a Claude Code
# tool_use input or an Antigravity tool_calls argument (JSON-quoted), where
# <name>.md has a Plan review count in khe-meta, this root's or the main
# checkout's. Windows writes the path with backslashes, single or escaped as
# two. Names hold neither slash, so only the plans folder is read. With $1, a
# JSON list of plan names, only those count. The pattern avoids a colon before
# the slash, which Git Bash could rewrite as a path list for Windows' jq.
plan_state() {
    local rc reviewed d
    rc="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    reviewed="$(for d in "$root/repos/khe-meta/plans" ${rc:+"${rc%/.git}/repos/khe-meta/plans"}; do
        [[ -d "$d" ]] && grep -l '^\*\*Plan review:\*\* [0-9]' "$d"/*.md 2>/dev/null
    done | sed 's#.*/##' | jq -R -n -c '[inputs] | map({key: ., value: true}) | from_entries')"
    [[ -n "$reviewed" ]] || reviewed='{}'
    [[ -z "${1:-}" ]] ||
        reviewed="$(jq -c --argjson only "$1" 'with_entries(select(.key[:-3] as $k | $only | index($k)))' <<<"$reviewed")"
    transcript_has 'any(((select(.type == "assistant") | .message | objects | .content | arrays | .[] | objects
                         | select(.type == "tool_use" and .input.command != $cmd) | .input),
                        (.tool_calls | arrays | .[] | objects | .args))
                       | .. | strings | decoded
                       | scan("(?:^|[^A-Za-z0-9._-])plans(?:\\\\{1,2}|/)([A-Za-z0-9_-][A-Za-z0-9._-]*[.]md)(?![A-Za-z0-9._-])")[0];
                   $want[.] == true)' "$reviewed"
}

# The running cards as {"<number>": {"repos": [...], "machine": ..., "plan": ...}},
# fetched once. cards.py gives up on GitHub after five seconds and exits 3 when
# it was not reached, 4 when gh is missing or not signed in.
read_cards() {
    [[ -z "$cards_rc" ]] || return 0
    local py=python3
    command -v python3 >/dev/null 2>&1 || py=python
    cards="$("$py" "$root/scripts/cards.py" gate 2>"$tmp_root/cards.err" </dev/null)"
    cards_rc=$?
    [[ $cards_rc -ne 0 ]] || jq -e 'type == "object"' <<<"$cards" >/dev/null 2>&1 || cards_rc=5
}

# This machine's name in scripts/cards.py, or nothing when the gate does not
# know it: a Linux is agent-vm only by its host name.
this_machine() {
    case "$(uname -s 2>/dev/null)" in
        Darwin) echo laptop ;;
        MINGW* | MSYS* | CYGWIN*) echo windows ;;
        Linux) [[ "$(uname -n 2>/dev/null)" =~ ^agent-vm(\.|$) ]] && echo agent-vm ;;
    esac
}

# Of the running cards for repo $1 that an earlier command in this session
# started, two lines: those another machine holds, in words, and those held
# here as {"<number>": <plan or null>}. Nothing when no transcript line parses.
# Here is machine $2, or when that is empty the one the session's own start of
# the card named. Only a command counts: the number in prose or in a file does
# not.
own_cards() {
    local started
    [[ ${#transcript_files[@]} -gt 0 ]] || return 0
    started="$(jq -R -n -c --arg cmd "$cmd" "$jq_decoded"'
        "(?:\\s|\\\\\n)+" as $gap
        | "(?:\"(?:\\\\.|[^\"\\\\])*\"|\u0027[^\u0027]*\u0027|\\\\.|[^\\s\"\u0027\\\\;&|()<>])+" as $word
        | "(?:--anyway(?:=|\($gap))\($word)\($gap))?" as $anyway
        | "[\"\u0027\\\\]*" as $quote
        | "cards\\.py\($quote)\\s+start\($gap)\($anyway)\($quote)#?([0-9]+)(?![0-9])(?:\($quote)\($gap)\($anyway)\($quote)([a-z-]+))?" as $start
        | reduce (inputs | fromjson? | objects) as $o (null;
            (. // []) + [$o
                | ((select(.type == "assistant") | .message | objects | .content | arrays | .[] | objects
                    | select(.type == "tool_use") | .input | objects | .command | strings),
                   (.tool_calls | arrays | .[] | objects | select(.name == "run_command") | .args | objects | .CommandLine | strings | decoded))
                | select(. != $cmd)
                | scan($start)])
    ' "${transcript_files[@]}" 2>/dev/null)"
    [[ -n "$started" && "$started" != null ]] || return 0
    jq -r --argjson started "$started" --arg repo "$1" --arg here "$2" '
        with_entries(.key as $n | .value.machine as $m
            | [$started[] | select(.[0] == $n) | .[1]] as $named
            | select($named != [] and (.value.repos | index($repo)))
            | .value.here = any(if $here != "" then $here else $named[] end; . == $m))
        | ([to_entries[] | select(.value.here | not) | "#\(.key) runs on \(.value.machine)"] | join(", ")),
          (with_entries(select(.value.here) | .value |= .plan) | tojson)' <<<"$cards"
}

# Files that are not code to the review and plan rules: docs and images.
doc_ext='^(md|txt|pdf|png|jpg|jpeg|gif|webp|svg)$'

tmp_root="$(mktemp -d)" && [[ -d "$tmp_root" ]] || fail "no temporary directory for the personal-data scan"
trap 'rm -r -f -- "$tmp_root"' EXIT

# A check runs on nvm's default Node and Homebrew's tools rather than the
# oldest Node and macOS's python3 on PATH, and waits for other sessions' checks.
# Without the helper, PATH stands and the check runs at once.
tool_path_prefix=""
. "${BASH_SOURCE[0]%/*}/nvm-default.sh" 2>/dev/null || {
    resolve_tool_path() { tool_path_prefix=""; }
    run_check() { bash -c "$1"; }
    open_turn() { return 1; }
}
rules_only=""

gate() {
    local dir="$1"
    repo_of "$dir" || return 0

    # Estate ADR-023: in a `pr: true` repo agent work reaches main through a
    # pull request, so a commit goes on a branch. The hook runs before the
    # command, so a `git switch -c` in the same call has not happened yet.
    if [[ "$(yaml_key pr)" == "true" ]]; then
        if [[ -z "$branch" ]] || is_default "$branch"; then
            [[ -n "$pr_skip" ]] ||
                fail "$label takes agent work through a pull request (estate ADR-023) and this commit would land on ${branch:-a detached HEAD}. Run 'git switch -c <branch>' as a command of its own first: a switch in the same call runs after this check. For an emergency, prefix the commit with KHE_PR_SKIP=\"<reason>\" and tell the operator why"
            pr_skipped+=("$label ${branch:-detached HEAD}")
        fi
    fi

    block() {
        {
            echo "commit-gate: personal data in what this commit adds to $label; commit blocked."
            printf '%s\n' "$@"
            echo "Remove it, or if it is a false positive add an allowlist entry with a reason"
            echo "to .claude/hooks/pii-rules.toml, or for a folder of one repo a line in"
            echo "pii-paths.conf beside it, which the operator approves. Values are redacted here on purpose."
        } >&2
        exit 2
    }

    tmp="$(mktemp -d "$tmp_root/gate.XXXXXX")" || fail "no temporary directory for $label"
    # git's empty tree, as the source of attributes and as a first commit's base.
    empty=4b825dc642cb6eb9a060e54bf8d69288fbee4904
    # An attribute or a low core.bigFileThreshold makes git call a text file
    # binary and show none of its lines, so the gate reads neither (--attr-source
    # needs git 2.41). No option
    # turns off info/attributes, which is refused instead.
    g() {
        GIT_ATTR_NOSYSTEM=1 git -C "$top" --attr-source="$empty" -c core.attributesFile=/dev/null \
            -c core.bigFileThreshold=2g -c core.quotePath=false "$@"
    }
    # The other way round, an attribute can show the text of a file that looks
    # binary (working-tree-encoding), so one g() calls binary is read like this.
    as_marked() { git -C "$top" -c core.bigFileThreshold=2g -c core.quotePath=false "$@"; }
    is_binary() { grep -aq '^Binary files ' "$1"; }
    [[ -s "$common/info/attributes" ]] &&
        fail "$label has a .git/info/attributes file, which can hide a file from the gate's checks. Move its lines to .gitattributes"
    base=HEAD
    g rev-parse -q --verify HEAD >/dev/null || base="$empty"

    # The hook runs before any same-call `git add`, so staged, unstaged and
    # untracked files may all end up in this commit. A scanned repo's diffs are
    # taken right beside its name lists, which must list the same files in the
    # same order. renamed.names keeps both sides of a rename for the code check.
    scanned=1
    [[ "$(yaml_key private)" == "true" ]] && scanned=
    list_changes() {
        { [[ -z "$scanned" ]] ||
            g diff --cached -U0 --no-color --no-ext-diff --no-textconv -M "$base" > "$tmp/staged.diff"; } &&
            g diff --cached --name-only -z -M "$base" > "$tmp/staged.names" &&
            { [[ -z "$scanned" ]] ||
                g diff -U0 --no-color --no-ext-diff --no-textconv > "$tmp/unstaged.diff"; } &&
            g diff --name-only -z > "$tmp/unstaged.names" &&
            g ls-files -z --others --exclude-standard > "$tmp/untracked.names" &&
            g diff --cached --name-only -z --no-renames "$base" > "$tmp/renamed.names" &&
            g diff --cached --raw -z --no-renames --no-abbrev --diff-filter=d "$base" > "$tmp/staged.raw"
    }
    list_changes || fail "git could not list the changes in $label (the gate needs git 2.41 or newer)"

    # Staged files are measured in the index, the rest on disk, so one that is
    # large in both is named twice. The index is asked by object id: on macOS git
    # rewrites a decomposed name in an argument and would not find it. A
    # submodule or an unmerged path has no size to read.
    big=
    oversize() {
        [[ "$1" -gt 10485760 ]] || return 0
        big="${big:+$big, }$2 ($(($1 / 1048576)) MB)"
    }
    names=() ids=
    while IFS= read -r -d '' rec && IFS= read -r -d '' f; do
        rec="${rec% *}"
        names+=("$f")
        ids+="${rec##* }"$'\n'
    done < "$tmp/staged.raw"
    i=0
    while read -r _ _ n; do
        oversize "${n:-0}" "${names[$i]}"
        i=$((i + 1))
    done < <(printf '%s' "$ids" | g cat-file --batch-check)
    [[ $i -eq ${#names[@]} ]] || fail "git could not measure the staged files in $label"
    while IFS= read -r -d '' f; do
        [[ -f "$top/$f" && ! -L "$top/$f" ]] && oversize "$(wc -c < "$top/$f")" "$f"
    done < <(cat "$tmp/unstaged.names" "$tmp/untracked.names")
    if [[ -n "$big" ]]; then
        [[ -n "$size_skip" ]] ||
            fail "$label commit may add a file over 10 MB: $big. Git history keeps it for good, so keep it out of git (.gitignore); where large files go is in estate ADR-055 (repos/khe-architecture/decisions/055-large-files-stay-out-of-git.md). A file from another session in this tree needs a worktree; to skip deliberately, prefix the commit with KHE_SIZE_SKIP=\"<reason>\" and tell the operator why"
        size_skipped+=("$label: $big")
    fi

    # A file name holding a newline is split here; its last part still carries
    # the real extension, so the split can only add code, never hide it.
    code="$(cat "$tmp/renamed.names" "$tmp/unstaged.names" "$tmp/untracked.names" | tr '\0' '\n' | awk -v docs="$doc_ext" '
        NF == 0 { next }
        { b = $0; sub(/.*\//, "", b); e = ""; if (b ~ /.\./) { e = tolower(b); sub(/.*\./, "", e) } }
        e ~ docs { next }
        !seen[$0]++ { n++; if (n <= 5) list = list (n > 1 ? ", " : "") $0 }
        END { if (n > 5) list = list ", and " (n - 5) " more"; printf "%s", list }')"
    if [[ -n "$code" && -z "$review_skip" ]]; then
        [[ -n "$review" ]] || review="$(review_state)"
        [[ -n "$review" ]] || review=unreadable
        skip_hint="to skip deliberately, prefix the commit with KHE_REVIEW_SKIP=\"<reason>\" and tell the operator why"
        [[ "$review" == unreadable ]] &&
            fail "$label commit includes code ($code) and the session transcript '${transcript:-none given}' could not be read to find a review, so a review cannot be seen either; $skip_hint, naming the unreadable transcript"
        [[ "$review" == yes ]] ||
            fail "$label commit includes code ($code) and no review ran in this session. Run /code-review in Claude Code, or the code-reviewer subagent in Antigravity, fix confirmed findings, then commit; files from another session in this tree need a worktree; $skip_hint"
    fi

    # Work state lives on cards (estate ADR-057), so code belongs to one that is
    # running. The root is khe here and khe-workspace on a card. Without GitHub
    # the commit passes and the operator is told; a missing login is refused.
    own=
    if [[ -n "$code" && "$(yaml_key plan_gate)" != "false" ]] &&
        grep -qE '^cards:[[:space:]]*true[[:space:]]*$' "$root/repos/repos.yaml" 2>/dev/null; then
        card_repo="$name"
        [[ "$name" != khe ]] || card_repo=khe-workspace
        card_hint="to skip deliberately, prefix the commit with KHE_CARD_SKIP=\"<reason>\" and tell the operator why"
        if [[ -n "$card_skip" ]]; then
            card_skipped+=("$label")
        else
            read_cards
            if [[ $cards_rc -eq 3 ]]; then
                card_unread+=("$label")
            elif [[ $cards_rc -ne 0 ]]; then
                fail "the running work cards could not be read, so $label commit cannot be matched to one: $(head -c 400 "$tmp_root/cards.err" 2>/dev/null); $card_hint"
            else
                here="$(this_machine)"
                own="$(own_cards "$card_repo" "$here")"
                own="${own//$'\r'/}" # Windows' jq ends its lines with CRLF
                away="${own%%$'\n'*}" own="${own#*$'\n'}"
                [[ -n "$own" ]] ||
                    fail "$label commit includes code and the session transcript '${transcript:-none given}' could not be read to find its work card; $card_hint, naming the unreadable transcript"
                if [[ "$own" == '{}' && -n "$away" ]]; then
                    where="${here:+this is $here}"
                    where="${where:-this session started it for another}"
                    fail "$label commit includes code ($code) and another machine holds its work card: $away, and $where. Commit there, or once that session has ended take the card over with 'python3 scripts/cards.py start <n> ${here:-<machine>} $card_repo --anyway \"<why>\"' as a command of its own; $card_hint"
                fi
                [[ "$own" != '{}' ]] ||
                    fail "$label commit includes code ($code) and no work card started in this session is running for $card_repo. Find or make one with scripts/cards.py (list, new), run 'python3 scripts/cards.py start <n> <machine> $card_repo' as a command of its own, then commit; a card that is running already can be started again; $card_hint"
                [[ -n "$here" ]] || card_unplaced+=("$label")
            fi
        fi
    fi

    # A change this large wants a reviewed plan. Added lines only: staged and
    # unstaged against the base (a rename read at its new path), plus every
    # untracked code file; lock files and binaries count nothing.
    if [[ -n "$code" && "$(yaml_key plan_gate)" != "false" ]]; then
        # Records are read NUL-separated, so no name can split; a name
        # holding a tab or newline is sized as code.
        sized() { case "$2" in *$'\t'* | *$'\n'*) printf '%s\tname.code\n' "$1" ;; *) printf '%s\t%s\n' "$1" "$2" ;; esac; }
        added="$({
            while IFS= read -r -d '' rec; do
                n="${rec%%$'\t'*}" p="${rec#*$'\t'*$'\t'}"
                # A rename record has an empty path, then the old and new names.
                [[ -z "$p" ]] && { IFS= read -r -d '' p; IFS= read -r -d '' p; }
                [[ "$n" == - ]] && n="$(as_marked --literal-pathspecs diff --numstat "$base" -- "$p" | cut -f1 | head -n 1)"
                sized "${n:-0}" "$p"
            done < <(g diff --numstat -z -M "$base")
            while IFS= read -r -d '' f; do
                [[ -f "$top/$f" && ! -L "$top/$f" ]] || continue
                n="$(g diff --no-index --numstat -- /dev/null "$f" | cut -f1 | head -n 1)"
                [[ "$n" == - ]] && n="$(as_marked diff --no-index --numstat -- /dev/null "$f" | cut -f1 | head -n 1)"
                sized "${n:-0}" "$f"
            done < "$tmp/untracked.names"
        } | awk -F'\t' -v docs="$doc_ext" '
            $1 == "-" { next }
            { b = $2; sub(/.*\//, "", b); e = ""; if (b ~ /.\./) { e = tolower(b); sub(/.*\./, "", e) } }
            e ~ docs || e == "lock" || b == "package-lock.json" || b == "pnpm-lock.yaml" { next }
            { n += $1 } END { print n + 0 }')"
        if [[ "$added" -gt 200 ]]; then
            if [[ -n "$plan_skip" ]]; then
                plan_skipped+=("$label ($added lines)")
            else
                # With a card known, only the plan that card names counts.
                [[ -n "$plan" && -z "$own" ]] ||
                    plan="$(plan_state "${own:+$(jq -c '[.[] | strings]' <<<"$own")}")"
                [[ -n "$plan" ]] || plan=unreadable
                plan_hint="to skip deliberately, prefix the commit with KHE_PLAN_SKIP=\"<reason>\" and tell the operator why"
                [[ "$plan" == unreadable ]] &&
                    fail "$label commit may add $added code lines, over 200, and the session transcript '${transcript:-none given}' could not be read to find a reviewed plan; $plan_hint, naming the unreadable transcript"
                [[ "$plan" == yes ]] ||
                    fail "$label commit may add $added code lines, over 200, and no tool call in this session named a repos/khe-meta/plans/<name>.md with a **Plan review:** count. Plan a change this large in plan mode with the plan-file skill and its plan-reviewer${own:+, and commit under the card that names it}; lines from another session in this tree need a worktree; $plan_hint"
            fi
        fi
    fi

    # Estonian that people read is written with the eesti-keel skill in hand.
    # Docs, private repos and plan_gate: false ones count too, since that is
    # where the stories and the printed rules are.
    estonian_hint="to skip deliberately, prefix the commit with KHE_ESTONIAN_SKIP=\"<reason>\" and tell the operator why"
    whole=(-U999999 --no-renames --src-prefix=a/ --dst-prefix=b/ --no-color --no-ext-diff --no-textconv)
    {
        echo "# staged" && g diff --cached "${whole[@]}" "$base" &&
            echo "# unstaged" && g diff "${whole[@]}" &&
            while IFS= read -r -d '' f; do
                [[ -f "$top/$f" && ! -L "$top/$f" ]] || continue
                g diff --no-index "${whole[@]}" -- /dev/null "$f"
                [[ $? -le 1 || -n "$estonian_skip" ]] ||
                    fail "git could not read the untracked file $f in $label to look for Estonian text; $estonian_hint"
            done < "$tmp/untracked.names"
    } > "$tmp/whole.diff" || fail "git could not list the changes in $label"
    LC_ALL=C awk -v repo="$name" -f "${BASH_SOURCE[0]%/*}/estonian-lines.awk" "$tmp/whole.diff" > "$tmp/estonian" 2>/dev/null ||
        [[ -n "$estonian_skip" ]] || {
        estonian_log stop "estonian-lines.awk failed"
        fail "estonian-lines.awk beside the gate is missing or failing, so Estonian text in $label cannot be seen; $estonian_hint"
    }
    if [[ -s "$tmp/estonian" ]]; then
        # Where, never what: the personal-data scan below has not run yet, and a
        # private repo has none.
        IFS=$'\t' read -r f n _ < "$tmp/estonian"
        first="$(wc -l < "$tmp/estonian" | tr -d ' ') line(s) of Estonian text, the first at $f:$n"
        if [[ -n "$estonian_skip" ]]; then
            estonian_skipped+=("$label")
            estonian_log "skip ($(reason_of KHE_ESTONIAN_SKIP))" "$first"
        else
            [[ -n "$estonian" ]] || estonian="$(estonian_state)"
            [[ "$estonian" == yes ]] || estonian_log stop "$first"
            [[ -n "$estonian" ]] ||
                fail "$label commit may add $first, and the session transcript '${transcript:-none given}' could not be read to find the eesti-keel skill; $estonian_hint, naming the unreadable transcript"
            [[ "$estonian" == yes ]] ||
                fail "$label commit may add $first, and this session did not use the eesti-keel skill. Call it (or read .claude/skills/eesti-keel/SKILL.md where it is not listed), go through the new texts by it, then commit; files from another session in this tree need a worktree; $estonian_hint"
        fi
    fi

    # Only added lines are scanned, so removing personal data never blocks.
    if [[ -n "$scanned" ]]; then
        rules="$root/.claude/hooks/pii-rules.toml"
        command -v gitleaks >/dev/null ||
            fail "gitleaks is not installed, so the personal-data scan cannot run. Install it with 'brew install gitleaks' or, on Linux, from the upstream release at https://github.com/gitleaks/gitleaks/releases"
        [[ -f "$rules" ]] || fail "$rules is missing"

        # File names come from the NUL-separated list in $2, not the diff headers,
        # which quote or mangle unusual paths; both list files in the same order.
        split_diff() {
            awk -v dir="$tmp" -v prefix="$3" '
                /^diff --(git|cc|combined) / {
                    if (n) { close(out); close(map) }
                    n++; ln = 0; out = dir "/" prefix n; map = out ".lines"; printf "" > out; printf "" > map; next
                }
                /^@@ / { split($0, h, " "); sub(/^\+/, "", h[3]); split(h[3], c, ","); ln = c[1]; next }
                n && /^\+\+\+ / && !ln { next }
                n && /^\+/ { print substr($0, 2) > out; print ln > map; ln++ }
            ' "$1"
            local i=0 f blocks
            while IFS= read -r -d '' f; do
                i=$((i + 1))
                printf '%s' "$f" > "$tmp/$3$i.name"
            done < "$2"
            # A file turned into a link is two blocks under one name, so the names
            # after it are one off: good enough to print, not to except a rule by.
            blocks="$(grep -acE '^diff --(git|cc|combined) ' "$1")"
            [[ "$blocks" == "$i" ]] || names_match=
        }

        names_match=1
        # A rule excepted in one folder of one repo, by pii-paths.conf beside the
        # rules. gitleaks reads stdin and sees no path, so its own allowlists
        # cannot say this. No file, or a line of another shape, excepts nothing.
        excepted() {
            [[ -n "$names_match" && -f "$root/.claude/hooks/pii-paths.conf" ]] || return 1
            # Through the environment: awk -v would read a backslash in a file name.
            repo="$name" rule="$1" file="$2" awk '
                BEGIN { repo = ENVIRON["repo"]; rule = ENVIRON["rule"]; file = ENVIRON["file"] }
                /^#/ || NF < 4 { next }
                $1 == repo && $2 == rule && $3 ~ /[^\/]\/$/ && index(file, $3) == 1 { ok = 1 }
                END { exit !ok }' "$root/.claude/hooks/pii-paths.conf"
        }

        split_diff "$tmp/staged.diff" "$tmp/staged.names" s
        split_diff "$tmp/unstaged.diff" "$tmp/unstaged.names" w
        plain=(-U0 --no-color --no-ext-diff --no-textconv)
        if is_binary "$tmp/staged.diff"; then
            as_marked diff --cached "${plain[@]}" -M "$base" > "$tmp/marked.diff" || fail "git could not list the changes in $label"
            split_diff "$tmp/marked.diff" "$tmp/staged.names" ms
        fi
        if is_binary "$tmp/unstaged.diff"; then
            as_marked diff "${plain[@]}" > "$tmp/marked.diff" || fail "git could not list the changes in $label"
            split_diff "$tmp/marked.diff" "$tmp/unstaged.names" mw
        fi

        i=0
        while IFS= read -r -d '' f; do
            [[ -f "$top/$f" && ! -L "$top/$f" ]] || continue
            i=$((i + 1))
            g diff --no-index -U0 --no-color --no-ext-diff --no-textconv -- /dev/null "$f" > "$tmp/u$i.diff"
            [[ $? -le 1 ]] || fail "git could not read the untracked file $f for the personal-data scan"
            printf '%s\0' "$f" > "$tmp/u$i.names"
            split_diff "$tmp/u$i.diff" "$tmp/u$i.names" "u$i-"
            if is_binary "$tmp/u$i.diff"; then
                as_marked diff --no-index "${plain[@]}" -- /dev/null "$f" > "$tmp/u$i.diff"
                [[ $? -le 1 ]] || fail "git could not read the untracked file $f for the personal-data scan"
                split_diff "$tmp/u$i.diff" "$tmp/u$i.names" "mu$i-"
            fi
        done < "$tmp/untracked.names"

        printf '%s\n' "$cmd" > "$tmp/m1"
        awk '{ print NR }' "$tmp/m1" > "$tmp/m1.lines"
        printf 'the commit command or message' > "$tmp/m1.name"
        if [[ "$cmd" =~ (^|[[:space:]])(-F[[:space:]]*|--file=|--file[[:space:]]+)([^[:space:];&|]+) ]]; then
            msg="$(unquote "${BASH_REMATCH[3]}")"
            [[ "$msg" = /* ]] || msg="$dir/$msg"
            if [[ -f "$msg" ]]; then
                cp -- "$msg" "$tmp/m2"
                awk '{ print NR }' "$tmp/m2" > "$tmp/m2.lines"
                printf 'the commit message file %s' "${BASH_REMATCH[3]}" > "$tmp/m2.name"
            fi
        fi

        # gitleaks runs from $tmp so a .gitleaksignore in the repo cannot silence
        # a finding, and --ignore-gitleaks-allow closes the inline allow comment.
        # scripts/pii-scan-range.sh, the CI scan, has the same hardening.
        found=()
        for chunk in "$tmp"/*.lines; do
            chunk="${chunk%.lines}"
            [[ -s "$chunk" ]] || continue
            [[ -f "$chunk.name" ]] || printf 'a changed file' > "$chunk.name"
            (cd "$tmp" && gitleaks stdin --config "$rules" --gitleaks-ignore-path "$tmp" \
                --redact --no-banner --no-color --log-level error --ignore-gitleaks-allow \
                --exit-code 3 --report-format json --report-path "$chunk.json" < "$chunk") 2> "$chunk.err"
            rc=$?
            if [[ $rc -eq 3 ]]; then
                n=0
                while IFS=$'\t' read -r rule idx; do
                    n=$((n + 1))
                    excepted "$rule" "$(cat "$chunk.name")" && continue
                    found+=("  $(cat "$chunk.name") line $(sed -n "${idx}p" "$chunk.lines"): $rule")
                done < <(jq -r '.[] | [.RuleID, .StartLine] | @tsv' "$chunk.json" 2>/dev/null)
                [[ $n -gt 0 ]] || found+=("  $(cat "$chunk.name"): a finding the report did not name")
            elif [[ $rc -ne 0 ]]; then
                {
                    echo "commit-gate: .claude/hooks/pii-rules.toml failed to load (gitleaks exit $rc); commit blocked."
                    head -n 3 "$chunk.err"
                } >&2
                exit 2
            fi
        done
        [[ ${#found[@]} -eq 0 ]] || block "${found[@]}"
    fi

    check="$(yaml_key check)"
    [[ -n "$check" ]] || return 0
    [[ -z "$rules_only" ]] || { : > "$tmp_root/has-check"; return 0; }

    resolve_tool_path
    # Only the gate itself holds the turn (9), not a check that outlives it.
    if ! out="$(exec 9>&-; cd "$top" && PATH="${tool_path_prefix:+$tool_path_prefix:}$PATH" run_check "$check" 2>&1)"; then
        {
            echo "commit-gate: '$check' failed in $label; commit blocked."
            echo "Fix the failure, then commit again. Last lines of output:"
            tail -n 40 <<<"$out"
        } >&2
        exit 2
    fi
}

# While another session's gate has the turn, the rules run first, so a commit
# they refuse does not wait. They run again after the wait, on what the commit
# holds by then. Past the wait the check runs beside the other one.
if open_turn && ! take_turn 0; then
    (rules_only=1; for d in "${dirs[@]}"; do gate "$d"; done) >/dev/null || exit 2
    [[ ! -e "$tmp_root/has-check" ]] || take_turn "${KHE_CHECK_WAIT:-300}"
fi
for d in "${dirs[@]}"; do gate "$d"; done
# A skipped rule is shown to the operator, not only to Claude.
msgs=()
skipped() {
    local reason
    reason="$(reason_of "$1")"
    msgs+=("commit-gate: $1 (${reason:-no reason given}): committing $2.")
}
[[ ${#pr_skipped[@]} -gt 0 ]] && skipped KHE_PR_SKIP "without a pull request on ${pr_skipped[*]}"
[[ ${#plan_skipped[@]} -gt 0 ]] && skipped KHE_PLAN_SKIP "without a reviewed plan on ${plan_skipped[*]}"
[[ ${#card_skipped[@]} -gt 0 ]] && skipped KHE_CARD_SKIP "without a work card in ${card_skipped[*]}"
[[ ${#card_unread[@]} -gt 0 ]] && msgs+=("commit-gate: GitHub was not reached, so no work card was checked for ${card_unread[*]}.")
[[ ${#card_unplaced[@]} -gt 0 ]] && msgs+=("commit-gate: this machine is not one the gate knows, so the work card of ${card_unplaced[*]} was matched only to the machine this session's start named.")
[[ ${#estonian_skipped[@]} -gt 0 ]] && skipped KHE_ESTONIAN_SKIP "Estonian text without the eesti-keel skill in ${estonian_skipped[*]}"
[[ ${#size_skipped[@]} -gt 0 ]] && skipped KHE_SIZE_SKIP "a file over 10 MB in ${size_skipped[*]}"
if [[ ${#msgs[@]} -gt 0 ]]; then
    jq -n --arg m "$(printf '%s\n' "${msgs[@]}")" '{systemMessage: ($m | rtrimstr("\n"))}'
fi
exit 0
