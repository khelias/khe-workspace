#!/usr/bin/env bash
# Prints, for each check command of a repo, whether the build ran it and how its last
# run ended, from the Claude action's execution file. For the log only: the PR's own CI
# is the check.
#
#   checks.sh <execution file> <repo>
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
night_checks "$2" | while IFS= read -r check; do
  jq -r --arg check "$check" '
    [.. | objects | select(.type? == "tool_use" and .name? == "Bash" and (.input.command? // "" | gsub("^\\s+|\\s+$"; "")) == $check) | .id] as $ids
    | [.. | objects | select(.type? == "tool_result" and (.tool_use_id as $id | $ids | index($id) != null))] as $runs
    | "\($check): " + (if ($runs | length) == 0 then "not run" elif ($runs | last | .is_error) == true then "failed" else "passed" end)' "$1"
done
