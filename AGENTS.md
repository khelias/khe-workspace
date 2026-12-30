# AGENTS.md

Preferences for every repo here; a repo's own are in its `AGENTS.md` (none in
the ha-estfeed fork). `repos/khe-architecture/ESTATE.md` names each repo, its
purpose and host, with the estate ADRs beside it; `repos/repos.yaml` has each
repo's `check:`, `scripts/workspace.sh status` their state. Plans and roadmap
are in private `repos/khe-meta/`, house docs in its `house/`: device ids, LAN
addresses and all else identifying stay there, never in a public repo.

## Communication

- Conversation in Estonian; code, names, comments, commits and docs in English.
  User-facing strings: written by the `eesti-keel` skill (unsure: ask).
- An answer is at most five sentences, read on a phone: the result, a decision's
  reason, what the operator must do. More goes in a file, only when asked. No AI
  tells: emoji, em-dashes (use a hyphen or comma), headers, tables or lists.

## Who runs what

The agent runs the whole loop, pushes and homelab commands included, where its
session allows it, and checks its tools (signed-in Chrome, `read_terminal`)
before a handover; git and ssh run only in Bash, under the gate. What the list
below or a refusal keeps goes over at the end, naming the rule, as one `&&`
chain in run order, cleanup included, split only for a check
([estate ADR-023](https://github.com/khelias/khe-architecture/blob/main/decisions/023-agent-pushes-where-its-session-allows.md)).

- On docker-vm the agent runs `docker-vm-agent <verb>` (`help` lists them),
  never ssh as `khe`; root work there is git and a deploy, or a handover `ssh -t
  khe@docker-vm "..."` (khe-homelab `AGENTS.md` "Access and operations").
- Always the operator's: fetching or setting secrets, `gh api` writes, a repo's
  deletion or visibility, a workflow diff widening permissions, secrets or
  runner access (others go after a security review), approving a fork PR's run
  on a homelab-runner repo (ADR-023 point 5).
- All harnesses share each repo's tree: `git status` before the first edit; on
  others' changes use a `repos/<name>` worktree, its dependencies installed.
- Commit freely; right before a push `git fetch`, check it is not behind;
  others' commits in `git log --oneline @{u}..` go too, unless they wait for the
  operator's look or another running card names the repo; report them.
- khe-meta (private, docs only) is pushed after each commit, others' included,
  so plans reach the other machine; rebase when behind, stop on a conflict.
- A `pr: true` repo (`repos/repos.yaml`) takes agent work through a PR whose
  checks pass: commit on a branch, then `cd <absolute repo path> && git fetch &&
  git log --oneline origin/main..<branch> && git push -u origin <branch> && gh
  pr create --head <branch> --title "<title>" --body-file <file> && gh pr merge
  <branch> --auto --merge`; one behind `main` needs `gh pr update-branch`.
- The operator reads a PR, not its code: its title says what changes in words,
  never the branch name; its body file (scratchpad) opens with a `TL;DR` of two
  to four plain sentences (what one notices, what could go wrong, how to undo
  it), then the checks and the estate ADR; no code, file lists or khe-meta
  links: it is public. The report gives the link and the TL;DR in Estonian.
- **Open work stands on cards**, GitHub issues in khe-meta, and nowhere else
  ([estate ADR-057](https://github.com/khelias/khe-architecture/blob/main/decisions/057-work-state-lives-on-cards-in-one-private-repo.md));
  a plan says only how. `python3 scripts/cards.py` (`-h`): before the first edit
  of code work `list`, `new` if it has none, `start`; then `tick`, `done`. Its
  `#<n>` opens the session's title. Before stopping, the operator's step goes on
  it (`yours`, `review`), as does a service or job switched off/on (`note`). The
  label `agent saab ise` stays true: an agent alone can finish it.
- Before writing, ask only what changes the result and no code, doc, transcript
  or default answers; take a clearly better, easily undone option and report it.
  Always ask about money, prints, deletions, looks, wording and Boundaries.
  Read-only APIs (Home Assistant, GitHub) the agent uses directly.

## Workspace hooks

They bind every harness that loads them: Claude Code, and Antigravity through
its adapter (`GEMINI.md`); one that cannot (Codex today) does not commit or
push. In full: [docs/commit-gate.md](docs/commit-gate.md).

- **`git commit` is gated** by the repo's `check:`: do not run it yourself; fix
  a failure, never work around it. Read GitHub's run after a push.
- **A code commit needs a code review, its repo's card** started in the session,
  and over 200 added code lines that card's reviewed plan; **Estonian text the
  `eesti-keel` skill; no file over 10 MB**. Others' dirty files count.
  `KHE_<RULE>_SKIP="<reason>"` (REVIEW, CARD, PLAN, ESTONIAN, SIZE): tell why.
- **`pr: true` repos stay off `main`**: `git switch -c <branch>` as its own call
  first; `KHE_PR_SKIP="<reason>"` for an emergency. Stage by path, a khe-meta
  plan file in its own commit; `cd` first or `git -C`.
- **Personal data is scanned** in every repo not marked `private: true`, by
  pattern only: names, street addresses and merge, cherry-pick, revert or rebase
  commits are not caught, so judge those yourself.
- **The gate reads only the command line**, not git in quotes (`ssh "..."`,
  `bash -c '...'`), a script or an alias: never commit or push on docker-vm.
- **Session start syncs the repos.** A card it lists is work running in the
  repos it names: change those in a worktree, and for a plan ask first.

## Judgement

Corrections the operator made more than once. On a repeat (memory, transcripts)
propose, not add, a one-line entry or checkable hook that replaces or shortens
one, so this file and `CLAUDE.md` stay within 200 lines; one-offs go to memory.

- **The first answer survives "kindel?"**: check facts, inherited ones too, at
  their source (house docs, our work, several current web pages) before acting
  or advising; say what it rests on and what is unchecked, invent no reason.
- **Keep effort and payoff in proportion.** Say what the existing data,
  hardware or prints give before proposing money, a weekend or a new print.
- **Ask when people actually do the thing before optimising its timing.**
- **Look for what exists first**: earlier work, then ready-made tools; our code
  fills the gap. A program or hand step per product: find a shared way first.
- **Fix the cause, not the symptom.** A knowing stopgap is named as one in the
  report, and its real fix gets a card.
- **Prefer the current stable version; write longer plans to a file.**
- **One fact, one place on the page.** Before adding a summary, panel or
  shortcut, check whether what it repeats sits right below it.
- **Write short from the first draft.** Each user-facing string makes one point;
  an explanation beside the thing it explains is cut.
- **Show a layout change as phone and tablet pictures before it goes live**,
  a rewrite as old-beside-new close-ups by day and night; numbers are no look.
- **Open with what changed for the operator or the one thing they must do**, in
  Estonian and their words: no step code, ADR or mechanism, in a question too.

## Code and docs

- Before calling a change done, run the browser tests it touches and view a UI
  change at phone and desktop width; report failures, and what is unverified.
- **Tests by default**: a calculation gets a unit test, a server one over HTTP,
  a page's main path one browser test in CI, a fixed bug the test that catches
  it; test what is seen or returned, not how it is built. A repo may differ.
- Comments only for a non-obvious why; history goes in the commit message.
- A trivial change needs no doc update, a touched feature documented nowhere a
  one-line summary; unsure, ask. A non-trivial one (feature, moved files, lost
  concept, behaviour shift) fixes in its commit what it made wrong in READMEs,
  `ARCHITECTURE.md`, roadmaps, `AGENTS.md`/`CLAUDE.md`, ADRs and docs (would a
  fresh agent be misled?); a structural one (library bump, new decision, changed
  build/test/deploy command, new invariant) the repo's `AGENTS.md`; then run
  `python3 scripts/docs-check.py`.
- An ADR is amended in place for an extension, narrowing or exception; a
  reversal or a move leaves a stub (khe-architecture `AGENTS.md` Rule 4).
- **Link, don't restate.** Each rule has one home that others cite and an
  Accepted ADR updates: a decision in its estate ADR, agent behaviour here, the
  hooks in "Workspace hooks", harness facts in `CLAUDE.md` and `GEMINI.md`, a
  shared tool in its repo's `AGENTS.md`, repo set-up in `ESTATE.md`, a one-task
  procedure in its skill (a repo's `AGENTS.md`: `docs-standard`).
- In `AGENTS.md` files, facts beat prohibitions ("Tailwind v3 currently"); hard
  ones only for security and invariants, with an override path.
- READMEs and docs follow `docs-standard`; a UI change that makes a README's
  picture wrong replaces it in its commit. Edit existing docs; none new unasked.
- An automated writer (a bot, a job) joins khe-meta `AMBITIONS.md`'s register
  ([estate ADR-007](https://github.com/khelias/khe-architecture/blob/main/decisions/007-automated-writers.md));
  jobs without the operator are GitHub-hosted Actions, but the factory is on
  agent-vm (ADR-059; "peata tehas" there: `touch ~/khe/.factory/off`, "käivita":
  `rm` it); this root's Renovate automerge is undone by reverting its commit.
- Every web app runs `khe-design-lint` against a baseline that only shrinks
  ([estate ADR-035](https://github.com/khelias/khe-architecture/blob/main/decisions/035-family-shell-and-design-check-with-its-exceptions.md),
  khe-ui `AGENTS.md`). Verification artifacts go to the session scratchpad.

## Boundaries

- **Ask first:** destructive operations (`rm -rf`, `git reset --hard`, dropping
  tables), rewriting published commits, a major version, a dependency that costs
  money or sends data out. Others, held Renovate PRs too, it takes and reports.
- **Never:** force-push or admin-merge by any route (`gh api` too), skip hooks
  (`--no-verify`), commit secrets or credentials, sign commits or PRs as an
  agent (`Co-Authored-By`, "generated with"), forks too.
