#!/bin/bash
# Fixture tests for `scripts/workspace.sh push`: local bare remotes in a
# temporary folder, nothing on the network. Runs under macOS /bin/bash 3.2.
set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test
unset CLAUDECODE AI_AGENT

failures=0
pass() { echo "ok   $1"; }
fail() {
    echo "FAIL $1"
    [[ -z "${2:-}" ]] || echo "     got: $2"
    failures=$((failures + 1))
}
expect_eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "$2"; fi; }
expect_has() { if [[ "$2" == *"$3"* ]]; then pass "$1"; else fail "$1" "$2"; fi; }
expect_lacks() { if [[ "$2" != *"$3"* ]]; then pass "$1"; else fail "$1" "$2"; fi; }

seed() {
    git init -q --bare -b main "$1.git"
    git clone -q "$1.git" "$1" 2>/dev/null
    git -C "$1" symbolic-ref HEAD refs/heads/main
    commit "$1" one
    git -C "$1" push -q -u origin main
}
commit() { git -C "$1" commit -q --allow-empty -m "$2"; }
remote() { git -C "$1.git" log -1 --format=%s main; }

# A root and repos a, b (pull requests only) and c, all in step.
new_fixture() {
    fx="$(mktemp -d "$work/f.XXXXXX")"
    root="$fx/root"
    seed "$root"
    mkdir -p "$root/scripts" "$root/repos"
    cp "$here/workspace.sh" "$root/scripts/workspace.sh"
    printf 'repos:\n  - name: a\n    url: unused\n  - name: b\n    url: unused\n    pr: true\n  - name: c\n    url: unused\n' \
        >"$root/repos/repos.yaml"
    for r in a b c; do seed "$root/repos/$r"; done
}

# Runs push in a pseudo-terminal, runs <hook> once the question shows, then answers.
push_with() {
    out="$(python3 - "$root/scripts/workspace.sh" "$1" "${2:-true}" <<'PY'
import os, pty, select, subprocess, sys, time
script, answer, hook = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execv("/bin/bash", ["/bin/bash", script, "push"])
seen, asked, end = b"", False, time.time() + 30
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        seen += chunk
    if not asked and b"[jah/ei]" in seen:
        asked = True
        subprocess.run(["bash", "-c", hook], check=True)
        os.write(fd, answer.encode() + b"\n")
code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
sys.stdout.write(seen.decode().replace("\r", "") + f"exit {code}")
PY
)"
}

new_fixture
commit "$root/repos/a" two
out="$("$root/scripts/workspace.sh" push </dev/null 2>&1)"
expect_eq "refuses without a terminal" "$?" 1
expect_eq "  and pushes nothing" "$(remote "$root/repos/a")" one
export CLAUDECODE=1
push_with jah
unset CLAUDECODE
expect_has "refuses an agent's terminal" "$out" "exit 1"
expect_eq "  and pushes nothing" "$(remote "$root/repos/a")" one

for no in ei "" j yes; do
    push_with "$no"
    expect_eq "'$no' pushes nothing" "$(remote "$root/repos/a")" one
done

commit "$root" root-two
commit "$root/repos/b" b-two
push_with jah
expect_has "shows the commit" "$out" " two ("
expect_lacks "leaves out a repo in step" "$out" "c:"
expect_has "says a pull request is needed" "$out" "b: 1 ootab, aga see repo vajab PR-i"
expect_eq "pushes a repo" "$(remote "$root/repos/a")" two
expect_eq "pushes the root" "$(remote "$root")" root-two
expect_eq "leaves main of a pull request repo" "$(remote "$root/repos/b")" one
expect_has "ends well" "$out" "exit 0"

push_with jah
expect_has "says when nothing waits" "$out" "Midagi ei ole üles lükata."

commit "$root/repos/a" shown
push_with jah "git -C '$root/repos/a' commit -q --allow-empty -m later"
expect_eq "pushes only what was shown" "$(remote "$root/repos/a")" shown

new_fixture
git clone -q "$root/repos/a.git" "$fx/other" 2>/dev/null
commit "$fx/other" theirs
git -C "$fx/other" push -q origin main
commit "$root/repos/a" ours
commit "$root/repos/c" c-two
push_with jah
expect_has "skips a repo that is behind" "$out" "GitHubis on 1 uuemat"
expect_eq "  and leaves its remote" "$(remote "$root/repos/a")" theirs
expect_eq "  while the others go up" "$(remote "$root/repos/c")" c-two

new_fixture
commit "$root/repos/a" two
commit "$root/repos/c" c-two
printf '#!/bin/sh\nexit 1\n' >"$root/repos/a.git/hooks/pre-receive"
chmod +x "$root/repos/a.git/hooks/pre-receive"
push_with jah
expect_has "names a push GitHub refuses" "$out" "a: ei läinud üles"
expect_eq "  still pushes the next repo" "$(remote "$root/repos/c")" c-two
expect_has "  and ends with an error" "$out" "exit 1"

new_fixture
commit "$root/repos/a" two
commit "$root/repos/c" c-two
push_with jah "git -C '$root/repos/a' commit -q --amend --allow-empty -m amended"
expect_has "skips a commit replaced meanwhile" "$out" "a: commit muudeti vahepeal"
expect_eq "  and leaves its remote" "$(remote "$root/repos/a")" one
expect_eq "  while the others go up" "$(remote "$root/repos/c")" c-two
expect_has "  and ends with an error" "$out" "exit 1"

new_fixture
git -C "$root/repos/a" remote set-url origin "$fx/gone.git"
push_with jah
expect_has "names a repo it could not fetch" "$out" "a: GitHubi ei saanud"
expect_lacks "  does not say nothing waits" "$out" "Midagi ei ole"
expect_has "  and ends with an error" "$out" "exit 1"

new_fixture
git -C "$root/repos/a" branch -q -m main trunk
push_with jah
expect_has "names a repo it cannot compare" "$out" "a: main'i ei saa"

new_fixture
commit "$root/repos/a" "$(printf 'evil\r\033[2K  harmless öö')"
push_with ei
expect_lacks "prints no control characters" "$out" "$(printf '\033')"
expect_has "  but keeps Estonian letters" "$out" "harmless öö"

new_fixture
git -C "$root" worktree add -q "$fx/copy" -b copy 2>/dev/null
cp -R "$root/scripts" "$root/repos" "$fx/copy/"
root="$fx/copy"
push_with jah
expect_has "refuses in a worktree of the root" "$out" "käivita see põhikaustas"

new_fixture
git -C "$root/repos/c" switch -q -c topic
commit "$root/repos/c" on-topic
push_with jah
expect_eq "a branch is not pushed" "$(remote "$root/repos/c")" one

((failures == 0)) || { echo "$failures failed"; exit 1; }
echo "all passed"
