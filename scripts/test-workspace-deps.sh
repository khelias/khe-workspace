#!/bin/bash
# Fixture tests for `scripts/workspace.sh deps`, with stub npm and node:
# nothing is installed or fetched. Runs under macOS /bin/bash 3.2.
set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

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

root="$work/root" calls="$work/calls"
mkdir -p "$root/scripts" "$root/repos" "$work/bin"
cp "$here/workspace.sh" "$root/scripts/workspace.sh"
printf 'repos:\n' >"$root/repos/repos.yaml"
for name in current stale fresh browser webkit plain; do
    mkdir -p "$root/repos/$name"
    printf '  - name: %s\n    url: unused\n' "$name" >>"$root/repos/repos.yaml"
    [[ "$name" == plain ]] || echo '{}' >"$root/repos/$name/package-lock.json"
done

# npm writes what a real `npm ci` ends with, or fails like one.
cat >"$work/bin/npm" <<SH
#!/bin/bash
echo "npm \$* in \${PWD##*/}" >>"$calls"
[[ ! -e "$work/npm-fails" ]] || { echo "npm error EROFS"; exit 1; }
mkdir -p node_modules
echo '{}' >node_modules/.package-lock.json
SH
cat >"$work/bin/node" <<SH
#!/bin/bash
echo "node \${*:2} in \${PWD##*/}" >>"$calls"
[[ ! -e "$work/node-fails" ]] || { echo "getaddrinfo EAI_AGAIN"; exit 1; }
[[ -e "$work/browsers-there" ]] || echo "Chromium 1 downloaded to /somewhere"
SH
chmod +x "$work/bin/npm" "$work/bin/node"

installed() {
    mkdir -p "$root/repos/$1/node_modules"
    echo '{}' >"$root/repos/$1/node_modules/.package-lock.json"
}
# Whole seconds apart: bash 3.2 compares no finer.
for name in current stale browser webkit; do installed "$name"; done
touch -t 202001010000 "$root/repos/current/package-lock.json" "$root/repos/browser/package-lock.json" \
    "$root/repos/webkit/package-lock.json" "$root/repos/stale/node_modules/.package-lock.json"
mkdir -p "$root/repos/browser/node_modules/playwright-core" "$root/repos/webkit/node_modules/playwright-core"
echo "devices['Desktop Chrome']" >"$root/repos/browser/playwright.config.ts"
mkdir "$root/repos/webkit/art"
echo "devices['Desktop Chrome']" >"$root/repos/webkit/playwright.config.ts"
echo "devices['iPhone 15']" >"$root/repos/webkit/art/playwright.phone.config.ts"

run_deps() {
    : >"$calls"
    out="$(PATH="$work/bin:$PATH" "$root/scripts/workspace.sh" deps "$@" 2>&1)"
    rc=$?
    called="$(cat "$calls")"
}

run_deps
expect_eq "all: exit 0" "$rc" 0
expect_has "stale: installed" "$called" "npm ci --no-audit --no-fund in stale"
expect_has "never installed: installed" "$called" "in fresh"
expect_lacks "current: left alone" "$called" "in current"
expect_lacks "no lock file: left alone" "$called" "in plain"
expect_has "browser: chromium only" "$called" "node install chromium in browser"
expect_has "browser: webkit where a config names a phone" "$called" "node install chromium webkit in webkit"
expect_has "browser: a download is named" "$out" "browser browser (chromium)"

touch "$work/browsers-there"
run_deps
expect_eq "second run: nothing to say" "$out" ""
expect_lacks "second run: no npm" "$called" "npm"

touch -t 202001010000 "$root/repos/stale/node_modules/.package-lock.json" "$root/repos/fresh/node_modules/.package-lock.json"
run_deps stale
expect_has "named: installed" "$called" "in stale"
expect_lacks "named: no other" "$called" "in fresh"

touch "$work/npm-fails"
run_deps fresh browser
expect_eq "npm fails: exit 1" "$rc" 1
expect_has "npm fails: says why" "$out" "npm error EROFS"
expect_has "npm fails: the next repo still runs" "$called" "in browser"
rm "$work/npm-fails"

touch "$work/node-fails"
run_deps browser
expect_eq "browser fails: exit 1" "$rc" 1
expect_has "browser fails: says why" "$out" "EAI_AGAIN"
rm "$work/node-fails"

run_deps nosuch
expect_eq "unknown repo: exit 1" "$rc" 1
expect_has "unknown repo: named" "$out" "missing nosuch"

echo
if ((failures > 0)); then echo "$failures failed"; exit 1; fi
echo "all passed"
