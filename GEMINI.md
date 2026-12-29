# GEMINI.md

Antigravity is configured here as a full coding agent for the KHE estate alongside
Claude Code. Workspace-wide preferences, repo index pointers (`ESTATE.md`,
`repos/repos.yaml`), push rules and boundaries come from `AGENTS.md`, which loads
alongside this file.

## Additional pointers

- `python3 scripts/cards.py list` (`py scripts/cards.py list` on Windows, outside the sandbox so `gh` can read its config and reach GitHub) - all open work; `repos/khe-meta/plans/` - how it is done, `repos/khe-meta/ROADMAP.md` - directions.
- `CLAUDE.md` - its "Workflow" applies here through the tool mapping below; its "Harness facts" are Claude Code's own (`agent-vm` among them). Antigravity does not run Claude's built-in skills.

## Antigravity's own

- **Commits and pushes go through the same gate.** `.agents/hooks/run-hook.mjs`
  runs `.agents/hooks/commit-gate-adapter.sh` (via Git Bash on Windows, `/bin/bash`
  on Unix), which wraps `.claude/hooks/commit-gate.sh` on `run_command`, so every
  rule in `AGENTS.md` "Workspace hooks" and [docs/commit-gate.md](docs/commit-gate.md)
  applies here too. Two differences from Claude Code: workspace `PreToolUse` hooks
  in Antigravity fail open on timeout or launcher failure (`run-hook.mjs --fail-closed`
  turns adapter crashes and non-zero exits into `deny`, while a `node` crash or
  timeout still fails open); and the gate's `KHE_PR_SKIP`, `KHE_CARD_SKIP`,
  `KHE_PLAN_SKIP`, `KHE_ESTONIAN_SKIP` and `KHE_SIZE_SKIP` messages become a
  `force_ask`, so each skip asks for your approval.
- **Review subagents.** `.agents/agents/` holds four read-only review subagents
  matching `.claude/agents/`: `code-reviewer`, `plan-reviewer`, `plan-checker`
  and `security-reviewer` (which reads `repos/khe-meta/THREAT-MODEL.md` first).
  Before committing code, invoke `code-reviewer` over the diff (and
  `security-reviewer` on internet-facing config, workflows or the commit gate),
  verify and fix confirmed findings, then commit. The gate reads that
  `code-reviewer` `invoke_subagent` call from the session transcript as the
  review. The skip stays a rare, deliberate exception (`AGENTS.md` "Workspace
  hooks").
- **Session start and question card hooks.** `.agents/hooks/run-hook.mjs` also
  runs `.agents/hooks/session-start-adapter.sh` on `SessionStart`
  (`scripts/workspace.sh sync` and `running`, without Claude's `memory-sync.py`)
  and `.agents/hooks/question-language-adapter.py` on `ask_question` (delegating
  to `.claude/hooks/question-language.py` to keep question cards in Estonian).
  Ask the operator before editing a repo a running card with a plan names.
- **Shared skills.** `.agents/skills.json` loads `.claude/skills/` directly without copying.
  Where they name Claude tools: the question card is `ask_question`, a subagent is
  `invoke_subagent` (using the matching agent in `.agents/agents/`), and `/goal`
  is user-triggered in the Antigravity chat UI.
- **Antigravity tools and workflow.** Use the built-in `browser` subagent for
  mobile and desktop UI checks (start local servers via `run_command` with
  `IsDaemon: true`), `image-generator` for visual drafts and illustrations, and
  `run_workflow` for parallel multi-repo audits or fan-out work. Recommend
  `/grill-me` before tricky plans, `/goal` for hands-off runs, `Orchestrator`
  for mechanical multi-step work, and `Neon` for reviews (including cross-model
  reviews of Claude branches and plans).
