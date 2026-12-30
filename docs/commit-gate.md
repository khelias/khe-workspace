# The commit gate

The full rules of the workspace commit gate, and the other workspace hooks.
The root `AGENTS.md` "Workspace hooks" keeps one line per rule a session
needs while working; this page holds how the gate reads a command and every
case it refuses. Each refusal explains itself in its message, so this page
is for changing the hooks or understanding a refusal, not for daily work.

## Where it runs

- The gate is `.claude/hooks/commit-gate.sh`, with `hook-bypass.awk`,
  `estonian-lines.awk` and `pii-rules.toml` beside it. Claude Code runs it as a `PreToolUse` hook on
  every Bash call; Antigravity runs it through `.agents/hooks/run-hook.mjs`
  and `.agents/hooks/commit-gate-adapter.sh`. What each harness's hook does
  when the gate itself fails is in `CLAUDE.md` "Harness facts" and `GEMINI.md`.
- It runs under macOS `/bin/bash` 3.2 on the laptop, bash 5 on agent-vm and
  Git Bash on Windows.
  It needs `jq`; without it, or without a readable command in the hook
  payload, every call is blocked.
- It has twenty minutes for a call, `check:` included (`timeout` in
  `.claude/settings.json` and `.agents/hooks.json`). Past that Claude Code blocks
  the commit, while Antigravity's docs say a timed-out hook does not block.
  The check's processes may run on: let them end before trying again.
- Checks of all sessions on a machine run one at a time, with at most four
  vitest workers (`.claude/hooks/nvm-default.sh`), so a
  commit in a repo with a `check:` may wait up to five minutes for another's;
  after that it runs beside it. A commit the rules refuse is refused before
  the wait. The queue needs `lockf` or `flock`, so Git Bash has none.
  vitest puts `VITEST_MAX_WORKERS` above its own flags: for a serial run write
  `VITEST_MAX_WORKERS=1` before the command, not `--maxWorkers=1`.
- On the laptop it runs `check:` on nvm's default Node and Homebrew's tools,
  because the desktop app hands the hooks and the Bash tool a PATH with
  every nvm version, oldest first, and `/usr/bin` (macOS's python3 3.9)
  before Homebrew (`.claude/hooks/nvm-default.sh`). The `node-path.sh`
  `SessionStart` hook puts the same two first in the Bash tool's PATH, and
  gives its commands the same vitest limit.
  agent-vm has no Homebrew.
- The gate reads no rule text from `AGENTS.md`; changing this page or
  `AGENTS.md` does not change what it does.

## Which repo a commit belongs to

The gate knows a repo listed in `repos/repos.yaml` by its git common dir
under `repos/` of the session root or the main checkout, so a worktree of
`repos/<name>` is gated wherever it sits, else by a remote that is its
`url:` or its checkout. Any other repo inside the workspace is blocked;
repos outside it, such as scratch repos, pass. It refuses rather than
passes when it cannot decide: a commit whose repo it cannot resolve (a
shell variable in `-C` or `cd`), a push or a call it cannot read.

A commit that names its repo another way, with `--git-dir`, `--work-tree`,
`core.worktree`, `GIT_DIR`, `GIT_WORK_TREE`, `GIT_COMMON_DIR` or
`GIT_INDEX_FILE`, is refused: write it with `-C`.

It follows a `cd`, `pushd` or `popd` only as far as the shell would: one in
a subshell, a pipeline or a `&` list ends there, and one that may not run
(after `&&` or `||`, inside `if`, `case` or a loop, at the end of a
pipeline), like a function definition or a `cd` it cannot read (behind
`command`, `eval` or an option, or as an argument), leaves a later git call
without `-C <absolute path>` refused. Put the `cd` first in the call or use
`git -C`.

## Before a commit, in this order

1. **`check:`.** The gate runs the repo's `check:` from `repos/repos.yaml`
   before the commit and blocks it on failure, with the last 40 lines of
   output. Fix the cause; never work around the gate. In khe-study,
   khe-stories and khe-retk the browser tests (all but a short set in
   khe-study) run on GitHub instead, and publishing waits for them: run the
   ones a change touches by hand, read the run after the push, and fix a red
   one, since later changes do not go live either until then. A worktree of
   `repos/<name>` needs its dependencies installed before the first commit.
2. **The code review.** A commit that may include code, in every gated
   repo, private ones included, needs a review in the session: any staged,
   unstaged or untracked file other than `md txt pdf png jpg jpeg gif webp
   svg` counts as code (a file without an extension is code; a rename
   counts both names). The evidence is read from the session transcript,
   once per session: in Claude Code a `Skill` call to `code-review`, in the
   transcript or a subagent's (a `/code-review` the operator types is not
   recognised), in Antigravity an `invoke_subagent` of `code-reviewer`. It
   is checked before the personal-data scan and `check:`.
   `KHE_REVIEW_SKIP="<reason>" git commit ...` skips only this check; an
   empty value or a mention inside a message does not. No readable
   transcript blocks a code commit. Another session's dirty files in the
   same tree count too: work in a worktree.
3. **A running work card.** While `repos/repos.yaml` opens with `cards: true`,
   a commit that may include code (as in point 2) needs a work card, a GitHub
   issue in khe-meta (estate ADR-057), that is marked running at that moment in
   this repo on this machine (its `**Töös:**` line, not its labels), and was
   started by a command of this session: `python3 scripts/cards.py start <n>
   <machine> <repo>`, `--anyway "<why>"` in any place, in an earlier call than
   the commit. A card that another machine holds is refused with that machine's
   name. The gate knows macOS as `laptop`, Git Bash as `windows` and a Linux
   whose host name is `agent-vm` as `agent-vm`; anywhere else the card must run
   on the machine that the session's own `start` named, and the operator is
   told. The root is `khe-workspace` on a card. One card covers a piece of
   work, not one commit, and a card another session left running on the same
   machine can be started again (from another machine, after `stop` or with
   `--anyway`). The gate asks GitHub once per call, through `cards.py gate`.
   When GitHub is not reached in five seconds the commit passes and the
   operator is told (in Antigravity a `force_ask`); a missing `gh`, a missing
   login, a rate limit or a missing Python blocks with the reason.
   `KHE_CARD_SKIP="<reason>" git commit ...` skips only this rule and is shown
   like the PR skip. A `plan_gate: false` repo needs no card. The evidence
   shows that a card of this repo was running, not that it is this change's
   card.
4. **A reviewed plan before a large commit.** A code commit that may add
   more than 200 code lines (staged and unstaged against `HEAD`, a rename
   read at its new path, plus untracked code files; deleted lines, lock
   files `package-lock.json`, `pnpm-lock.yaml` and `*.lock`, and binaries
   count nothing) needs a reviewed plan used in the session: a structured
   tool call, in the transcript or a subagent's, that names
   `plans/<name>.md` (a Claude Code `tool_use` input, an Antigravity
   `tool_calls` argument, the path with slashes or Windows' backslashes),
   whose file in `repos/khe-meta/plans/` of the root or the main checkout has
   a `**Plan review:** <number>` line. It is checked after the review and
   before the personal-data scan, and the transcript is read only over the
   line; none readable blocks.
   `KHE_PLAN_SKIP="<reason>" git commit ...` skips only this rule and is
   shown to the operator like the PR skip (in Antigravity a `force_ask`);
   it may stand beside the other skips. A repo marked `plan_gate: false`
   in `repos/repos.yaml` is not sized: khe-workshop-data, whose large
   commits are print records. Three limits: another session's dirty files
   count (the answer is a worktree); one commit is counted, so a large
   change in small commits passes; and the evidence shows a reviewed plan
   was used in the session, not that it is this change's plan. With the card
   rule on, the plan must be the one the session's running card links as
   `[Plaan](...)`.
5. **`pr: true` repos stay off `main`.** In a repo that `repos/repos.yaml`
   marks `pr: true` (estate ADR-023) it refuses a commit on `main`, the
   remote's default branch or a detached HEAD. It runs before the command,
   so `git switch -c x && git commit` in one call is checked against the old
   branch: run the switch as a command of its own first.
   `KHE_PR_SKIP="<reason>" git commit ...` skips only this rule, for an
   emergency; the gate passes the reason to the harness, which shows it to
   the operator in its own way (Claude Code as a message, Antigravity as a
   `force_ask`). It may stand beside `KHE_REVIEW_SKIP` in either order.
6. **No file over 10 MB.** In every repo, private ones included, it refuses
   a commit that may add or change a file over 10 MB (10,485,760 bytes):
   staged ones by their size in the index, unstaged and untracked ones by
   their size on disk, images and PDFs too. History keeps such a file for
   good, and where large files go instead is
   [estate ADR-055](https://github.com/khelias/khe-architecture/blob/main/decisions/055-large-files-stay-out-of-git.md).
   An ignored file, a large file already in git that does not change
   and a deleted one pass; a renamed one counts. It runs before the review
   check. `KHE_SIZE_SKIP="<reason>" git commit ...` skips only this rule and
   is shown to the operator like the PR skip. It sees one commit at a time,
   so many files just under the line still add up, and not a file the same
   call makes before it commits.
7. **Personal data.** In every repo, the root included, unless
   `repos/repos.yaml` marks it `private: true`, the gate scans the lines the
   commit adds (staged, unstaged, untracked) and the message against the
   gitleaks patterns in `pii-rules.toml` (MAC, isikukood, phone, Estonian
   coordinates, e-mail, LAN address). Pattern-only: names and street
   addresses are not caught and stay a judgement call. Commits made by
   merge, cherry-pick, revert or rebase are not scanned, and a same-call
   `git add -f` is refused: force-add first, then commit. A false positive
   gets an allowlist entry with a reason in `pii-rules.toml`, or, for
   invented data in one folder of one repo, a line in `pii-paths.conf` that
   the operator has approved. A missing
   gitleaks, a missing or broken rules file, or a file git cannot read
   blocks the commit, and so does a scan that gets no temporary directory
   or whose repo git cannot list the changes of. Attributes do not hide a
   file: for this scan and the line count of point 4 the gate reads the
   changes without `.gitattributes`, `core.attributesFile` and
   `core.bigFileThreshold` (git 2.41 or newer), and once more with them when
   a file looks binary, since `working-tree-encoding` can store it as text. It
   refuses a commit in a repo with a filled `.git/info/attributes`. Only a
   file that is binary both ways goes unscanned.
8. **The `eesti-keel` skill for Estonian text.** In every repo, private and
   `plan_gate: false` ones included, a commit that may add a line of Estonian
   that people read needs the skill used in the session, once: in Claude Code
   a `Skill` call to `eesti-keel` or a `Read` of its `SKILL.md`, in
   Antigravity a `view_file` of that file, in the transcript or a subagent's.
   `estonian-lines.awk` finds the lines in the staged, unstaged and untracked
   files. A line counts when one stretch of its text has two words or more
   and one has `õ`, `ä`, `ö`, `ü` or a double `a` or `u`, or two are common
   Estonian words (`ja`, `siis`, `kuni`; `on` and `see` are English too, so
   those two count only side by side), or it stands where Estonian is kept:
   a file named `et`, an `et:` key, `lang="et"`. Comments, tests, lock files,
   a line that only moved and Markdown do not count, except the Markdown that
   is published (khe-bunny-tales `stories/` and `kids/`, khe-makett `makett/`).
   A story moved into one of those folders counts as new. Not seen: a single
   word, a short text without any of those signs, a script or stylesheet line
   over 5,000 characters (a bundle), what follows the first 20,000 characters
   of any other line, and without those signs also the later lines of a plain
   YAML value or template string and a `#` line inside a Python string.
   It is checked after the plan and before the personal-data scan.
   `KHE_ESTONIAN_SKIP="<reason>" git commit ...` skips only this rule and is
   shown to the operator like the PR skip. Each stop and skip is a line in
   `~/.local/state/khe/estonian-gate.log`, which names the file and line, not
   the text, since the personal-data scan has not run yet. The gate sees that the skill was
   opened, not that it was followed. In 2026-12 it saw about nine in ten of an
   audit's corrected lines, and it stops about one commit in six.

## Staging

The gate refuses `git add -A`, `git add .`, `git add -u` and `git commit
-a`, which would sweep another session's files into the commit. Stage by
path. A plan file in `repos/khe-meta/plans/` is committed by its own path,
in its own commit.

## Skipping hooks

The gate refuses `--no-verify` and `-n` on a commit, `--no-verify` on a
push, and core.hooksPath overrides (`-c` or `--config-env`, an included
config file, `GIT_CONFIG_*` before a commit or push, `git config
core.hooksPath`), behind any wrapper such as `timeout` or `xargs`.
`hook-bypass.awk` reads them with shell quoting, so a message or heredoc
that only mentions one passes. The same awk reads every shell command for
all the gate's rules, so a quoted, escaped or `$'...'` subcommand (`git
"commit"`, `git c\ommit`) is still a commit or push, and one behind a git
option the gate cannot read, or inside `$(...)`, backticks or `<(...)`, is
refused. Without that file a call that commits, pushes or runs `git config`
or `gh` is blocked.

## Commits and pushes by another name

The gate refuses what would commit or push without looking like it, in any
repo:

- an alias set in the call (`-c alias.*`, `--config-env=alias.*`), and
  `GIT_CONFIG_*` before any git call, which can set one; `GIT_CONFIG_NOSYSTEM`
  and an empty or `/dev/null` `GIT_CONFIG_GLOBAL` or `GIT_CONFIG_SYSTEM` pass;
- `git send-pack`, `git http-push`, `git subtree push` and `git commit-tree`;
- a `git config` write of `alias.*`, `include.path`, `includeIf.*.path`,
  `push.default`, `push.followTags`, `remote.pushDefault`, `remote.*.push`,
  `remote.*.mirror`, `remote.*.receivepack`, `remote.*.vcs`,
  `branch.*.pushRemote`, `core.sshCommand`, `core.gitProxy` or
  `core.askPass`, which would change later pushes. Reading or unsetting them passes.

## Pushes

Estate ADR-023 keeps these with the operator; the gate refuses:

- any force push (`--force*`, `-f`, `--mirror`, a `+ref`), also one that
  `remote.*.mirror` or `remote.*.push` in the repo's config makes;
- deleting `main` (the default branch) or `--prune`, in any repo;
- a push that moves `main` of a `pr: true` repo, a bare `git push` there
  from `main` included, and `--all`, a lone `:` or `push.default=matching`
  there;
- in a repo with a `release_tag:` in `repos.yaml`, `--tags`, `--follow-tags` or a ref matching it;
- a wildcard refspec in a `pr: true` repo or one with a `release_tag:`;
- `--repo`, which names the repo in a second place;
- a remote that is a shell pattern (`../khe-*`);
- a push in a call that also adds, changes or removes a remote or its config,
  which the gate reads as it was before the call: run the change as a command
  of its own first;
- a push it cannot read: a value from a variable, `GIT_DIR` or
  `GIT_WORK_TREE`, any global option before `push` but `-C`, or `HEAD`
  after a branch switch in the same call;
- a push that could run a command of its choosing: `--receive-pack`,
  `--exec`, `GIT_SSH*`, `GIT_CONFIG_*`, an ASKPASS, `GIT_PROXY_COMMAND`,
  `GIT_EXEC_PATH`.

These rules hold for the repo the push runs in and for every listed repo it
reaches. The gate finds those as git does: from the remote, URL or path on the
command line, else the branch's or the repo's default remote, through
`pushurl`, `insteadOf` and `pushInsteadOf`, and with the refspecs and the
upstream that the repo's config adds. After a branch switch in the same call a
push that names no remote is checked against every remote the repo has.

## GitHub writes

A write through `gh api` would go around every rule above, so the gate passes
only reads there. It refuses, for the operator to run:

- `gh api` with a method other than GET or HEAD, or with a field or `--input`
  and no `-X GET`; on `graphql`, a `mutation`, or a query that is a file or a
  variable; options given in a variable;
- `gh pr merge --admin` and `gh repo sync --force`;
- `gh repo delete`, `rename` and `archive`, and `gh repo edit` with
  `--visibility` or `--default-branch`;
- `gh release delete` and `delete-asset`;
- setting or deleting a secret or variable (`gh secret`, `gh variable`);
- `gh alias set` and `import`, which could hide any of these.

Pull requests, workflow runs, `gh release create` and a repo's description and
topics stay with the agent.

## What it cannot see

The gate reads the command line only: a git command inside a quoted string
with spaces (`ssh "..."`, `bash -c '...'`), a script or an alias made
earlier is not seen, and neither is a `gh` call inside one or a GitHub write
by `curl`. That is why a session never commits or pushes on docker-vm.

## Session start and the other hooks

- **Every session start syncs the repos.** The session-start hook, which
  Claude Code's `SessionStart` hook (`.claude/hooks/session-start.sh`) and
  Antigravity's adapter both run (Codex has none yet), fast-forwards each
  repo under `repos/` that is on a clean `main` (`scripts/workspace.sh
  sync`). The root is never fast-forwarded, since its hooks run outside the
  sandbox: `behind` asks for a pull after reading what changed. It prints
  only what needs a look: `missing`, `branch`, `dirty`, `ahead` and `failed`
  name a repo it did not update, `npm ci` one whose packages are older than
  its lock file, until `scripts/workspace.sh deps` has run (a lock file in a
  folder of the repo is named once, for an `npm ci` there). A `#<n>:` line is a running work card and the repos it changes; one
  ending in `quiet <h>h` has seen no change on the card and no commit in its
  repos for six hours, and may be a session that ended. `work cards not read`
  means that GitHub did not answer, not that nothing runs.
- From the laptop's personal instance, Claude Code's session start also
  syncs this workspace's memory with agent-vm (`scripts/memory-sync.py`); a
  `memory sync:` line names the notes that came from agent-vm, a note that
  differed on both machines or a sync that stopped.
- On a Mac it also runs `scripts/disk-care.sh`, which deletes the Metal
  archives Blender leaves in the user's cache folder for each run once they
  are a day old, and prints a `Disk:` line when under 20 GB is free.
- A Claude Code turn cut by an API error leaves a line: the `StopFailure`
  hook `.claude/hooks/stop-failure.sh` (async, never blocks) appends the UTC
  time, session id, error (`rate_limit` for the usage limit) and transcript
  path to the main checkout's gitignored `.claude/state/stop-failures.log`,
  trimmed to 200 lines. It covers both instances; `next` reads how a
  session ended with `scripts/session-ends.py`, of its own instance only.
- A `PreToolUse` hook on the question card,
  `.claude/hooks/question-language.py` (in Antigravity through
  `.agents/hooks/question-language-adapter.py` on `ask_question`), refuses a
  card with a question or an option description in English; it passes what it
  cannot read.
- A `Stop` prompt hook in `.claude/settings.json` sends a turn back when it
  ends on a choice in prose instead of the question card, or asks leave for a
  step of the agent's own: that one it does if `AGENTS.md` allows it, else it
  asks with the card. It does not judge language or clarity: tried on past
  turns on 2026-12-22, the small model took Estonian for English. It
  lets through a turn a hook already sent back, which should let a `/goal`
  run's turns pass.
