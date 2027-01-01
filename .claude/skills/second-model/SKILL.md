---
name: second-model
description: Get a blind second opinion from a model outside Claude's family - Gemini, read-only, through the operator's Antigravity subscription - with scripts/second-model.sh. Use when eesti-keel sends a public Estonian text to its blind read, beside the code-reviewer agent on a risky change of a public repo (scripts/second-model-diff.sh), and when the operator asks what Gemini or Antigravity thinks, for another model's view, or to "räägi antigravityga". Holds how to write the brief, what may never be sent, and how to weigh the answer.
---

# Second model

Claude reviewing Claude has a fresh view but may share the blind spots. Gemini is another family. It
argues well and is also wrong: it finds, you decide.

## What may be sent

Only what is public or is about to be: Google may keep it, its people may read it, and turning
telemetry off does not end that. Never family, client or order data, khe-meta, `house/`, device ids,
addresses, names or a secret. A text that mixes them is cut first or not sent.

## A risky change of a public repo

Beside the `code-reviewer` agent, before the commit, when a fault would be costly or hard to see: touch,
pointer and sound on phones, timing and races, saved data and its migrations, dates and statistics, caching
and offline, money, sign-in. Not for words, looks, docs or a change of a few plain lines.

```bash
scripts/second-model-diff.sh <repo> "<what the change is for, a sentence>" [<commit or range>] [-- <path>...]
```

It reads what is staged, or the change since a commit or in a range. It refuses a private repo, a secret and
the personal data that has a pattern; a name, a street address or another remote's branch it does not know,
so read the diff for those first. It stops at 15 reads a day and under 30% of the week.

Start it in the background with the reviewer: about two minutes and a third of a percent of the week. On
exit 1, 2 or 3 go on with Claude's review alone. Name in the report what only Gemini found, so that it shows
whether it earns its place.

Six excerpts with a fault that was found later, read blind on 2027-01-01: Gemini saw five, Claude four; only
Gemini saw that `touch-action` stood on a pseudo-element, where a phone does not read it. The slower
`gemini-4-neon-high` saw the same five at twice the cost.

## Ask about a text

1. Write one file in the scratchpad, `brief.md`: the task first, then the whole text (strings numbered,
   each with where it stands), under 30 KB. Gemini can open no file, so a path in it is useless.
2. The task stands alone: what the text is, who reads it, what to look for, the shape of the answer,
   "leave out what is good", "mark sure or doubtful". It never holds your opinion, a suspicion or
   another reader's answer; a model shown a conclusion agrees with it.
3. Run it in the background, outside the sandbox, and finish your own reading before you open the answer:

   ```bash
   scripts/second-model.sh <brief.md>
   ```

   About two minutes and 1% of the weekly limit for 90 strings. `SECOND_MODEL=<id>` picks another
   model (`agy models`).

**Exit 3** (no Antigravity on this machine) or **1** (limit, sign-in, timeout): go on with the Claude
reader alone and say in the report that no second model read it. Do not retry in a loop, switch to an
API key or turn on AI credits: the operator pays for no more than the subscription.

When the session itself runs in Antigravity, the other family is Claude: give the same brief to a clean
`claude -p --tools "" --strict-mcp-config --setting-sources "" < brief.md`, from an empty folder.

## Weigh

Check each finding at its source (EKI, the code, the page) before acting on it. Found by both readers:
likely real. Found by one: as good as its evidence; Gemini faults good sentences too, "sure" included. Report what was taken and what was dropped, in a
sentence, not both lists.

A plan is in khe-meta and so never goes out.
