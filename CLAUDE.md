# CLAUDE.md

@AGENTS.md

## Workflow

Call review agents (opus, no Edit/Write) without `model`. Run the workspace's
skills unasked at default effort; no `/effort ultracode` or workflows unasked.

- **Plan** a non-trivial change in plan mode with the `plan-file` skill,
  reviewed by `plan-reviewer` (the gate wants one for a large commit);
  **execute** its `/goal` line, **checked against the plan** by `plan-checker`.
- **Review** every code change (not docs-only) before committing: `/simplify`,
  then `/code-review` medium (`high` if risky or public; via `code-reviewer` off
  opus); add `/security-review` via `security-reviewer`, whose report does not
  end the turn, for an internet-facing surface (the adventure proxy, nginx,
  Cloudflare or tunnel config, GitHub Actions workflows) or the commit gate.
  Verify, fix and name dropped findings.
- **See it working** (UI: `/run` in the browser pane); **close out** with
  `retro`; `agent-metrics` weekly; `docs-standard` for READMEs and docs.
- **Ask with the question card** (`AskUserQuestion`, recommended option first)
  when a turn would end on the operator's choice or before open-ended work; not
  for what code or a default answers, nor mid-`/goal` unless blocked.

## Harness facts

- **The gate is a `PreToolUse` hook on every Bash call** with `"onFailure":
  "block"`: if it breaks, every root session's Bash is blocked, so revert it by
  edit. An operator-typed `/code-review` is not the review.
- **The Bash sandbox blocks raw TCP and network tools**: WebSocket scripts, `git
  push`, `gh`, `ssh` and checks of unpushed work (sandboxed git may miss
  branches, worktrees, `origin/main`) need `dangerouslyDisableSandbox: true`;
  `curl` and REST do not; `docker-vm` needs Tailscale.
- **Skills and agents load only from this root's `.claude/`** (`.agents/skills`
  links there for Codex), not a repo's, nor in a session started in
  `repos/<name>`; a new skill goes here, scoped with `paths:`. Grep reaches
  `repos/` only through `.rgignore`. A root desktop worktree has no `repos/`.
- **The browser pane reads only this root's `.claude/launch.json`**, run from
  here; serve a build with `python3 -m http.server <port> --directory <dir>`.
- **The work account's instance** refuses any `rm`, destructive git, kubectl,
  helm and docker, reading `.env*`, `ssh` and `git push`: hand those over.
  Revert by edit in either instance.
- **The personal instance** (`CLAUDE_CONFIG_DIR=~/.claude-isiklik`) has none:
  the gate is the net, Boundaries apply; auto mode may stop config deletes or
  bulk scripts, not inline Python on named entities. On agent-vm (`~/khe`) its
  sandbox has no retry, git, `git push` and `gh` work in it, no browser pane:
  [khe-homelab `infrastructure/agent-vm.md`](https://github.com/khelias/khe-homelab/blob/main/infrastructure/agent-vm.md),
  [docs/agent-vm-sessions.md](docs/agent-vm-sessions.md).
