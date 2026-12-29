# The night agent

Every night at 02:00 UTC `.github/workflows/night.yml` takes up to three cards
the operator labelled `öösel`, has Claude build each, and opens a pull request
for each that passes the checks. Nothing merges by itself. What came of the night
stands on the cards, and the morning list (the skill `next`, `hommik`) reads them
and whether the last run failed. Why it is built this way is in
[estate ADR-058](https://github.com/khelias/khe-architecture/blob/main/decisions/058-the-night-agent-opens-pull-requests-for-labelled-cards.md);
the scripts are in `.github/workflows/night/`. Only the operator pushes a change to
that folder or to `night.yml`.

## Giving a card to the night

1. The card has exactly one `repo:` label, of a repo in
   `.github/workflows/night/repos.txt`, is in the queue (Todo) and waits for
   nothing. One assigned to the operator is fine: the label hands it over.
2. Its text has a section `## Avalik ülesanne` that says what is wanted. The
   section ends at the next heading, at the progress block or at the edge of the
   Agendile fold; a card where no end is found is refused.
3. **Read the section before labelling.** It is the only part of the card that
   leaves khe-meta, and it becomes public: the run's artifacts and the pull
   request can be read by anyone. The scan catches keys, phone numbers with +372, e-mail
   addresses, ID codes and coordinates, never a name or a street address.
4. Add the label `öösel`, last. A change to the text, the title or the `repo:`
   label after it takes the approval away. No agent adds the label.

A card does not get the label when it is about how something looks, sounds or
feels to the touch, since no check sees that, or when it needs a change in
khe-home-assistant's `config/`, which runs the house and which no check reads
before the merge, or in the part of khe-stories that runs on the home server
(`build/` and what it imports). The night agent refuses both itself.

## What comes back

The card loses the label as soon as it is taken, and ends in one of two places:

- **In review, with the pull request's link.** Merge it, or close it. A draft
  means that the second model found something important or did not finish. The
  next run closes the card of a merged pull request, unless the card has open
  steps of the operator's or open parts, and gives back the card of one closed
  unmerged.
- **Back with the operator,** with a question or the reason nothing came of it.
  Answer in the section and add `öösel` again. A labelled card that breaks a rule
  above comes back the same way before anything is built; one that only waits, for
  another card or for its last pull request, keeps the label.

A red check on the pull request is not always the change's fault: khe-stories'
"Server image" most often means a new hole in the base image. GitHub mails a run
that failed; start a new one rather than re-run it, since a re-run picks nothing.

## Set-up

Two GitHub Apps, private to the account, with no webhook:

| App | Permissions | Installed on |
|---|---|---|
| `khe-night` | Contents: write, Pull requests: write, Metadata: read, Workflows: none | khe-stories, khe-sites, khe-home-assistant |
| `khe-night-cards` | Issues: write, Metadata: read | khe-meta |

Three environments in this repo, each limited to the branch `main`:

| Environment | Holds | Used by |
|---|---|---|
| `night-model` | `CLAUDE_CODE_OAUTH_TOKEN` | `build` and `review`, the only jobs with a model |
| `night-app` | `NIGHT_APP_ID`, `NIGHT_APP_KEY` | `post` |
| `night-cards` | `CARDS_APP_ID`, `CARDS_APP_KEY` | `select`, `take`, `recheck`, `cards` |

**A new repo** needs required checks on its `main`, the `khe-night` App on it,
a line in `repos.txt` with the check commands the build can run, what its
checks need in `night.yml`'s set-up steps, and a test card. Look first at what its
workflows run with a key in hand or put live on a merge, and refuse those files in
`apply.sh`: `cards/` and `house3d/` of khe-home-assistant, which its deploy copies
into the house, are still to be decided. Never this repo,
khe-architecture, khe-meta or another private repo.

## Turning it off

Disable the workflow "Night agent" in this repo's Actions. To take its access
away as well, uninstall both Apps and revoke the subscription token in claude.ai's
settings. Open pull requests are closed by hand,
and a merged one is undone by reverting it.

## Changing it

`bash .github/workflows/night/select-test.sh`, `apply-test.sh` and
`cards-test.sh` run over saved answers with no network, and in CI. The rules a
card has to pass are in `approved.jq`, those of a patch in `apply.sh`. A change
to either, or to `night.yml`, takes a security review and the operator's push.
