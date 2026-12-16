# Sessions on agent-vm

agent-vm is a Debian VM where the personal Claude Code instance runs with
the workspace cloned to `~/khe`. Its set-up, sandbox, permissions, MCP
servers and threads are in khe-homelab
[`infrastructure/agent-vm.md`](https://github.com/khelias/khe-homelab/blob/main/infrastructure/agent-vm.md);
this page holds what a session there needs that the runbook does not say
yet, until it moves there.

- The config dir is the default `~/.claude`, not `~/.claude-isiklik`.
- bash is 5, with gawk and upstream gitleaks; the commit gate runs
  unchanged.
- Bash runs in a strict sandbox with no `dangerouslyDisableSandbox` retry;
  git, `git push` and `gh` work inside it.
- There is no browser pane and no Claude in Chrome; Playwright stands in,
  with its Chromium in `~/.cache/ms-playwright` (runbook "Sandbox").
- Data and picture work uses `~/.local/share/khe/py-tools/bin/python`
  (pandas, numpy, Pillow, matplotlib, trimesh).
- ha-estfeed and khe-albums need a newer Python than Debian's, and no
  `python3.14` is on `PATH`: a worktree's venv is built with
  `"$(uv --no-cache python find 3.14)" -m venv .venv` (the sandbox cannot
  write uv's cache), then installed as the repo says (ha-estfeed needs
  `--config-settings editable_mode=compat`).
- Parallel sessions use `repos/<name>` worktrees, as on the laptop.
- The laptop's personal instance is the fallback when the VM is down.
