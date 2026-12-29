# khe-workspace

[![CI](https://github.com/khelias/khe-workspace/actions/workflows/ci.yml/badge.svg)](https://github.com/khelias/khe-workspace/actions/workflows/ci.yml)

Workspace root for the KHE estate, for one person working on it with coding
agents. Open this folder in Claude Code, Codex or any tool that reads
[`AGENTS.md`](https://agents.md/): every KHE repo sits under `repos/`, and
the AI-agent configuration sits here, once.

## How it works

[`AGENTS.md`](AGENTS.md) holds the preferences and rules every agent follows
in every repo, tool-agnostic. [`CLAUDE.md`](CLAUDE.md) adds Claude Code's
workflow and harness facts, [`GEMINI.md`](GEMINI.md) Antigravity's.
`.claude/` holds the settings, the custom skills and the hooks, among them
the commit gate that runs each repo's check before a commit; `.agents/`
points Antigravity at the same skills and gate. `repos/repos.yaml` lists the
repos this workspace clones into `repos/`, with each one's check.

- **Plain nested clones, not submodules.** Every repo is worked on at its
  latest `main` and deploys on its own; submodules would add a pin-bump
  commit here for each change elsewhere.
- **Gitignored `repos/` has two side effects in Claude Code**, both handled:
  Grep skips it (`.rgignore` puts it back), and skills inside a repo load
  only in a session started in that repo.
- **Built-ins over custom skills.** Plan mode, `/goal`, `/code-review` and
  `/run` cover plan, execute, review and verify; `CLAUDE.md` and the
  `plan-file` skill say when to use each. A custom skill is added only for
  knowledge no built-in can have.
- **Small on purpose.** Standards ([agents.md](https://agents.md/)) over
  frameworks, and every file earns its place.

The layout follows the common 2026 multi-repo pattern for coding agents, see
[Repo-of-Repos](https://raffertyuy.com/raztype/repo-of-repos-pattern/) and
[Structuring Claude Code for multi-repo workspaces](https://karun.me/blog/2026/03/26/structuring-claude-code-for-multi-repo-workspaces/).

Every night the factory, a session on a VM of our own that starts by itself, finishes one
ready work card with these same rules, gate and review agents
([ADR-059](https://github.com/khelias/khe-architecture/blob/main/decisions/059-the-factory-finishes-ready-cards-on-agent-vm.md)).

## Run it

The hooks need bash, `git`, `jq`, `python3`, `gitleaks`, `gh` and `node` on
PATH. On Windows that bash is Git Bash, `python3` comes from the Python
Install Manager (python.org's installer gives only `python` and `py`), and
git must check out LF line
endings and real symlinks before the first clone:
`git config --global core.autocrlf false` and
`git config --global core.symlinks true`.

The repo checks need more there. Turn on Developer Mode (for the symlinks) and
set once, then restart the apps that run commits:
`npm config set script-shell "C:\Program Files\Git\bin\bash.exe"`,
`setx PYTHONUTF8 1` and `setx MSYS winsymlinks:nativestrict`, and install
`tzdata` into the default Python (`python3 -m pip install tzdata`).

Repos with Python dependencies (khe-albums, khe-bunny-tales, khe-home-assistant,
khe-house3d, khe-kavand, khe-makett, ha-estfeed) keep them in their own `.venv`,
whose programs are in `.venv/Scripts` on Windows; khe-makett's needs `tzdata`
too. ha-estfeed's tests need Linux or macOS (Home Assistant), so commit there
from agent-vm or the Mac.

```bash
git clone https://github.com/khelias/khe-workspace.git
cd khe-workspace
scripts/workspace.sh clone
```

`scripts/workspace.sh status` shows each repo's branch and dirty state;
`pull` fast-forwards the clean ones, and `sync`, which every session start
runs, does so for the repos on `main` and only reports this folder's own
updates. `deps` brings the Node packages and test browsers of every repo, or of
the named ones, up to date, the browsers in Playwright's own cache. Apart from this workspace's own memory folder, which the session
start keeps the same on the laptop and agent-vm, and Blender's day-old cache
files, which it deletes on a Mac, nothing outside this folder is touched, so
`~/.claude/` and `~/.codex/` keep serving other projects.

## More

- [ESTATE.md](https://github.com/khelias/khe-architecture/blob/main/ESTATE.md) -
  every repo in the estate, what it is for and where it runs

## Licence

MIT, see [LICENSE](LICENSE).
