#!/usr/bin/env bash
# Looks for secrets (gitleaks' own rules) and personal data (the workspace's rules)
# in text on its way out of the night agent: a card's public section, a patch's added
# lines, a PR's text, a question.
#
#   scan.sh <file>     exit 0 clean, 1 a finding (the rule printed, never the value), 2 cannot run
#
# The rules see no names and no street addresses (docs/night-agent.md says so).
set -euo pipefail
rules="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/.claude/hooks/pii-rules.toml"
[ -f "$rules" ] || { echo "scan: the personal-data rules are missing" >&2; exit 2; }
command -v gitleaks >/dev/null || { echo "scan: needs gitleaks" >&2; exit 2; }
[ -f "${1:-}" ] || { echo "usage: $0 <file>" >&2; exit 2; }

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/empty"
found=0
# From an empty directory and with no ignore file or inline allow, so nothing in the
# text or in a checkout can switch a rule off. The same flags are in .claude/hooks/commit-gate.sh
# and scripts/pii-scan-range.sh: change all three together.
for set in secrets personal-data; do
  config=
  [ "$set" = secrets ] || config="$rules"
  rc=0
  (cd "$tmp/empty" && gitleaks stdin ${config:+--config "$config"} --gitleaks-ignore-path "$tmp/empty" --redact --no-banner \
    --no-color --log-level error --ignore-gitleaks-allow --exit-code 3 \
    --report-format json --report-path "$tmp/$set.json") < "$1" > /dev/null 2>&1 || rc=$?
  case "$rc" in
    0) ;;
    3) found=1; echo "scan: $set: $(jq -r '[.[].RuleID] | unique | join(", ")' "$tmp/$set.json" 2>/dev/null || echo 'a finding')" ;;
    *) echo "scan: gitleaks could not run (exit $rc)" >&2; exit 2 ;;
  esac
done
# gitleaks knows Anthropic's API keys, not the subscription token the model's jobs hold.
if grep -qE 'sk-ant-[a-z0-9]+-' "$1"; then found=1; echo "scan: secrets: anthropic-token"; fi
exit "$found"
