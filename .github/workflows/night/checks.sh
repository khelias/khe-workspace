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
    [.. | objects | select(.type? == "tool_use" and .name? == "Bash") | {id, line: (.input.command? // "" | gsub("^\\s+|\\s+$"; ""))}
      # The check itself, or a longer command with it inside, as in "npm test | tail".
      | select(.line == $check or (.line | split($check) | .[1:] | any(test("^($|[\\s;|&)])"))))] as $uses
    | [.. | objects | select(.type? == "tool_result") | . as $r | $uses[] | select(.id == $r.tool_use_id) | {alone: (.line == $check), bad: ($r.is_error == true)}]
    | "\($check): " + (if length == 0 then "not run"
      elif last.alone then (if last.bad then "failed" else "passed" end)
      # The exit code is then not the check'"'"'s own.
      elif last.bad then "last seen in a longer command, which failed or was denied"
      else "last seen in a longer command, which ended well" end)' "$1"
done
