#!/usr/bin/env bash
# Have Gemini answer a brief: a second opinion from outside Claude's model family.
#
#   scripts/second-model.sh <brief.md>    the task and the text it is about, in one file
#
# It runs on the operator's Antigravity subscription (`agy`, no API key), from an empty folder, with
# every file read, file write, command, connector and page fetch denied: Gemini knows the brief and
# what it can search on the web. Google may keep and read what is sent.
# Prints the answer. Exit 0 answered, 1 asked but no answer, 2 wrong use, 3 no second model here.
# When and how to use it: .claude/skills/second-model. Tests: scripts/test-second-model.sh.
set -euo pipefail

model=${SECOND_MODEL:-gemini-4-neon-medium}
# a deny rule beats every allow rule and mode, the operator's own settings included; useG1Credits
# off: a spent quota is a failed call, never a purchase
settings='{"useG1Credits":false,"permissions":{"allow":[],"deny":["read_file(*)","write_file(*)","command(*)","mcp(*)","read_url(*)","execute_url(*)","download_url(*)"]}}'

if [ $# -ne 1 ] || [ ! -f "$1" ] || [ ! -r "$1" ] || ! grep -q "[^[:space:]]" < "$1"; then
    echo "usage: scripts/second-model.sh <brief.md>" >&2
    exit 2
fi
# the brief travels on the command line, which Windows cuts at 32 KB
if [ "$(wc -c < "$1")" -gt 30000 ]; then
    echo "the brief is over 30 KB: split it" >&2
    exit 2
fi
brief=$(cat < "$1")

PATH="$PATH:$HOME/.gemini/bin"
if ! command -v agy >/dev/null; then
    echo "no second model here: Antigravity's agy is not installed" >&2
    exit 3
fi

empty=$(mktemp -d)
trap 'cd /; rm -rf "$empty"' EXIT
cd "$empty"
# without the keys a machine set up for the paid API fails here instead of billing it
if ! answer=$(env -u GEMINI_API_KEY -u AGY_ADC_AUTH agy --model "$model" --mode accept-edits --disable-slash-commands --settings "$settings" \
        --print-timeout 500s -p "$brief" < /dev/null); then
    echo "the second model did not answer" >&2
    exit 1
fi
if [ -z "${answer//[[:space:]]/}" ]; then
    echo "the second model gave an empty answer" >&2
    exit 1
fi
printf '%s\n\n[%s]\n' "$answer" "$model"
