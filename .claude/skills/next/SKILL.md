---
name: next
description: Answer "what should I do next" from what the estate already records - unfinished work first, then ready roadmap items, all sized against the time the operator has and checked against git, and on the operator's word starts the startable plans. Writes no file; the counterpart of retro. Use when the operator asks what to do next, what is pending, or "mis järgmiseks", and when they say "pane tööd käima" or "start the ready work".
---

# Next

`retro` writes the estate's state; this reads it. Write nothing: no roadmap,
plan or tracker edits. Step 6 is the one action: it starts sessions, and
only on the operator's words. The answer is short, and in Estonian like the rest
of the conversation. Do not quote LAN addresses, MACs or device ids from
plan or house files; say what the item is instead.

## 1. Time budget

Take it from the operator's words (`/next õhtu`). Otherwise ask once with
`AskUserQuestion`: about an hour, an evening, or a weekend. It sizes
everything in steps 2 and 3. An answer that names no time: rank without a
budget and size each item.

## 2. Unfinished work

Repos, PRs and CI in one call from the workspace root, with the sandbox
off (`dangerouslyDisableSandbox: true`): sandboxed git does not always see
the remote refs, and then reads unpushed commits as none. The root itself
is not in `repos.yaml`, hence the last line.

```bash
for r in $(awk '/^[[:space:]]*- name:/{print $3}' repos/repos.yaml); do
  git -C repos/$r fetch --quiet
  gh pr list --repo khelias/$r --state open --json number,title,author,createdAt,statusCheckRollup --jq ".[]|\"$r#\(.number) \(.author.login) \(.createdAt[:10]) ci=\([.statusCheckRollup[]?|(.conclusion // .state)]|unique|join(\",\")) \(.title)\""
  gh run list --repo khelias/$r --branch main --status completed --limit 20 --json workflowName,conclusion --jq "group_by(.workflowName)|map(.[0])|.[]|select(.conclusion!=\"success\")|\"$r CI: \(.workflowName) \(.conclusion)\""
  gh workflow list --all --repo khelias/$r --json name,state --jq ".[]|select(.state!=\"active\")|\"$r workflow: \(.name) \(.state)\""
done
scripts/workspace.sh status
scripts/workspace.sh running
git fetch --quiet && git log --oneline @{u}..
python3 scripts/docs-check.py --meta
```

- Docs off the standard (`AGENTS.md` "Code and docs"): list what
  `docs-check.py` prints, grouped by repo, as one item; each `META` line
  carries its fix.

- Ahead of upstream: unpushed commits (`git -C repos/<name> log --oneline
  @{u}..`). Behind: a pull. Dirty: untracked `__pycache__` and other build
  output is leftover, not work; any other dirty file may be another
  session's, so say so rather than call it abandoned.
- A Renovate PR is held for review once its CI is green and it is more than
  a day old. A failed CI on a PR or on `main` is an item of its own.
- A workflow that is not active is reported, each one by name: something
  switched it off, and the reason should be in its plan's Status, or under
  **Waiting** in the Backlog when there is no plan.
- A push, a PR merge and VM diagnosis are the agent's where its session
  allows (estate ADR-023): list them as work, not as the operator's. Offer
  the operator only what `AGENTS.md` "Who runs what" keeps with them (a
  foreign commit in the push, a workflow diff, a khe-ui tag, secrets,
  destructive commands), or every push where the session refuses it.

Plans in `repos/khe-meta/plans/`: open `- [ ]` steps, or a Status line (in
any of its forms) that is not done. A plan with no Status, no Outcome and
no ticked step whose last commit (`git log -1 --format=%cs`) is under 14
days old may be written but not started. Plans from before `retro`
(2026-10-17) often lack Status and Outcome; that alone does not make them
unfinished. Then sort the open steps:

- A push step is done when that repo is not ahead of upstream. In a
  `pr: true` repo the work sits on a branch instead: it is done when
  `git branch -r --contains <branch tip>` lists `origin/main`.
- A step that runs only on a condition ("if HA does not come up") is not
  open.
- A step whose work is in the repo's `git log` since the plan's date is
  done; that is drift, for step 4.
- A step only the host or a UI can show (Proxmox, NPM, UniFi, runner
  backups) goes in one line of things to check by hand, not counted.
- A plan named like credentials (`*password*`, `*secret*`): do not open
  it. Give its name and open-step count, and let the operator size it.
- Read each open plan's `**Autonomy:**` and `**From you:**` lines
  (`plan-file` skill). A plan with From you `before: ...` is the
  operator's item: name what it asks. A done plan with From you `after:
  ...` (a look after a deploy, a handed-over push) is one line for the
  operator, ranked below unfinished work.
- `scripts/workspace.sh running` (in the block above, since sandboxed git
  may miss refs): a line ending in ` quiet <h>h` has seen no commit in six
  hours, an item for the operator to confirm or clear. It may have ended,
  or be a run on the other machine whose commits are not pushed yet. At the limit in
  `AGENTS.md` "Who runs what", say so: a further run waits.
- `.claude/state/stop-failures.log` in the main checkout: lines from the
  last day name sessions an API error cut (the usage limit among them);
  give each one's session id and error as one item to resume or close.
- A done plan whose `**Caught:**` line still says `pending` (the
  operator's look or the push outcome): one line asking the operator for
  it, ranked below unfinished work. `retro` then updates the line.

The agent-loop numbers on `khe.ee/agents/`: when the last refresh, `git -C
repos/khe-architecture log -1 --format=%cs --grep='^agent-loop numbers$'
origin/main`, is more than seven days old, one item of about ten minutes:
the `agent-metrics` skill.

## 3. Ready roadmap items

Sources, in this order: the Backlog at the top of
`repos/khe-meta/ROADMAP.md` (already ordered, with sizes and blockers; check
each against git, it can drift), Horizon 1 of the same file, the
near-term sections of each repo's `ROADMAP.md`, and the first measurable
steps in `repos/khe-meta/AMBITIONS.md` and the repos' Ambitions sections.
Read them even when step 2 found plenty: the operator may want new work.

- **Ready.** List only ready plans (`plan-file` skill, the header) as
  ready, and the rest with what they wait for. Drop an item whose "Waits
  for" names something not yet done, checked at the blocker's source. Note the blocker that holds up the most
  items: clearing it may be the best candidate.

## 4. Drift

Only for what steps 2 and 3 looked at, not a full audit: a plan step or
roadmap item still open whose work is committed, or marked done with no
commit to show; a `Last reviewed:` line older than 30 days (a file without
one is fine). Name it; fixing it is `retro`'s job or the operator's.

## 5. Rank and answer

Rank everything from steps 2 and 3 together:

1. Time-sensitive: a date, a season or a release makes it due (the monthly
   Home Assistant release PR, trip dates in khe-trips, the heating season
   in `repos/khe-meta/house/`, a grace period ending).
2. Unfinished before new: finish before starting.
3. Internet-facing or security work before the rest.
4. Older before newer.

Size each item: its own Estimate when it has one, otherwise yours, marked
as yours. An item too big for the budget can be named with the slice that
fits.

The answer: at most three items, each with why now, its size against the
budget and its one next action, and which one you recommend. Then, one line
each and only when there is something: the rest still open, decisions
waiting on the operator, things to check by hand, housekeeping (a pull,
leftover files), drift. Blocked items stay out, except the one blocker
worth clearing.

End by asking which to take. A non-trivial pick goes to plan mode as
the `plan-file` skill describes.

## 6. Start the ready work

Only when the operator says "pane tööd käima" or "start the ready work", in
a desktop-app session of the personal instance on opus: `start_session`
needs the desktop app, and a session cannot start one on a stronger model
than its own. Steps 1 to 5 still run first, without the budget question
and the closing question.

- Slots: three minus the lines `scripts/workspace.sh running` prints
  (root `AGENTS.md` "Who runs what").
- Picks: startable plans (`plan-file` skill) in step 5's rank, each with
  no repo that a Running line or an earlier pick names, until the slots
  are filled.
- Each with `mcp__ccd_session__start_session`: `initiation` `user_asked`,
  `context` `fresh`, `use_worktree` false, this session's permission mode,
  the model from the plan's `## Run`. The advisor cannot be passed to a
  session: every new session reads the one saved in user settings
  (`advisorModel` in the instance's `settings.json`). A "sonnet with
  `/advisor opus`" pick starts on sonnet once that is opus; when it is
  not, ask the operator to run `/advisor opus` here first. An opus pick
  would get that advisor too, so it waits for a batch with no advisor
  picks, and the report says so. The brief is the
  Run line, the plan's TL;DR and: "On a khe-meta `index.lock` or a rejected
  push, wait a minute, rebase onto `origin/main` and retry."
- Then `mcp__ccd_host__request_keep_awake`, and the report: what started,
  in which session; what was startable but left out, and why (an overlap,
  no slot, no `## Run`); that each goal arrived as a brief, without the
  goal evaluator or its turn cap; that the laptop must stay open and on
  power; and that a cut by the usage limit resumes only if the app's
  "Auto-continue when limits reset" is on, which this cannot see.
