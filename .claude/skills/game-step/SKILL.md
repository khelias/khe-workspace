---
name: game-step
description: Take one Lallipall game (khe-study) one step further by its own page - read docs/games/<id>.md, play the game first, change one thing, play the same way again beside the old one, show both to the operator, and write down what was learnt. ALWAYS use before changing how a khe-study game plays, looks or gets harder, when the operator says a game is dull, unclear, too easy or too hard, when they tell what a child did in a game, and when they ask which game to work on next. Not for a bug fix that leaves the play as it is.
---

# One step for one game

The games were once remade by plans that went over all of them at once, and
nobody could say why a game was as it was. So: one game, one change, written
down on the game's page in khe-study `docs/games/`, whose `README.md` holds
the order the games are taken in.

**Told what a child did?** Write it under the page's "Seen" first, dated and
in the child's own act ("taps the first animal without listening"), without
name, age or kinship, since the repo is public. Then see whether it changes
"Next" or the game's place in the list.

## 1. Pick

The game the operator names, else the first in the README's list. Read its
whole page, then the ADR points and the code it leans on. The first step under
"Next" is the candidate; what a child or the operator has said since goes
before it. `git worktree list` and the root's `scripts/cards.py list` show
whether another session holds the game: then ask, or take the next one. The
step gets its own card there (`new`, `start`), named after the game.

## 2. Play before you touch it

As the child the step is for (the page says which, else grade 1), at that
child's start level (`src/games/startLevels.ts`), by real touches, one whole
round and a second one straight after. Film it with a Playwright script in the
scratchpad: the dev server on a port of its own (restart it after an edit, or a
test talks to an old copy of a module), a learner seeded as `learnerAtLevel` in
`e2e/fixtures.ts` does with its `schoolStage`, a fixed `?seed=`, the moves from
the game's `e2e/*.spec.ts`, and a picture at each moment something changes. Say
in one sentence what is weakest, and what the pictures show for it. If that is
not what "Next" says, the page was wrong: mend the page, then go on.

## 3. One change

Write the step as: what the child will do, hear or see that they do not now,
and which file draws it, read and not guessed from the page. Check it
against these, and drop it if one fails:

- **In the move.** What is learnt is the move itself, not a question before it.
- **Taught, developed, turned, left.** The new thing is met where it is seen
  and safe, gets harder, then is turned round once; later levels bring
  something else, not more of it.
- **"Keep" holds.** A change that breaks a line there needs the operator.
- **The younger child's round** changes only when it is the one meant.

A new kind of play is a playable draft first, on a branch. Over about 200
lines, or a rule in an ADR: a plan (`plan-file`).

## 4. Play it again, the same way

The same child, level, seed and moves as in step 2, old beside new, phone and
tablet, Chromium and WebKit (the script launches either; the repo's own tests
run Chromium only). Look at the pictures and not only at the tests.
Better: keep it. Not better, or only different: take it back and write that
under "Tried", which is worth as much.

A script shows whether a thing can be done. It never shows that it is fun:
write `script`, never `a child`.

## 5. Show, then write down

- The operator plays old and new before it goes live: the old at
  games.khe.ee/study, the new built from the branch and served by `npx vite
  preview --host --port <free>` on the Mac, with the school year to choose.
- One thing to watch for when a child plays, taken from "Worked, if". Not
  "did they like it": children say yes to be kind.
- In the change's own commit: the page (Ladder, Seen, Tried, Next, never more
  than three steps) and the README's line; `src/games/__tests__/pages.test.ts`
  checks the form.
- Until the operator has played it the card stands at `review`, then `done`;
  the card "Lallipalli järgmine mäng" stays open for the next step.
- Two steps on one game in a row without a child having played between them is
  one too many: take another game.

The sources of this procedure are in khe-meta `plans/lallipall-game-pages.md`.
