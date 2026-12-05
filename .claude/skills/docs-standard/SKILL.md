---
name: docs-standard
description: The estate's standard for a repo's README and its AGENTS.md, where its other docs live, and what GitHub shows for it - the README's sections in order, the picture, the doc layout under docs/, and the description, homepage and topics in repos/repos.yaml that docs-check.py compares. Use when writing or reviewing a README or a repo's AGENTS.md, adding, moving or linking a doc, setting up a repo's GitHub page, or fixing what docs-check.py reports.
paths:
  - "**/README.md"
  - "**/docs/**"
  - "**/AGENTS.md"
  - "**/ROADMAP.md"
  - "**/ARCHITECTURE.md"
  - "**/DESIGN.md"
  - "**/SECURITY.md"
  - "**/LICENSE"
  - "repos/repos.yaml"
---

# Docs standard

The always-loaded docs rules (the sweep after a change, "Link, don't
restate", no new doc files unasked) stay in the root `AGENTS.md` "Code and
docs"; the sweep there is a judgement call, not a hard rule. This skill is
the layout those rules point to. `python3 scripts/docs-check.py` from the
workspace root reports where a repo leaves it, and `--meta` adds what GitHub
shows.

## Writing or reviewing a README

A README is for people, and it holds what rarely changes.

1. Line 1 is `# <repo name>`.
2. At most three badges: CI, then Deploy or CodeQL where the repo has them,
   the npm version for a published package.
3. One paragraph on what it is and for whom, with its live address and, in
   bold, the product's public name when it has one.
4. For anything with a screen, one picture under `docs/`, taken from the
   public page at desktop width in the light theme and linked to that page.
   A UI change that makes the picture wrong replaces it in the same commit.
5. Then only the sections the repo needs, under these names: `## How it
   works`, `## Run it`, `## Where it runs`, `## More`, `## Licence`.
6. No versions, counts, file trees, full command lists or rules: those live
   in `package.json`, `AGENTS.md`, `ARCHITECTURE.md` or the code.

Exceptions: a private repo has no badges and no licence section and says in
one sentence why it is private. A fork keeps its upstream's shape, and the
profile README (`khelias`) GitHub's profile shape.

## Adding or moving a doc

- At the root: `README.md`, `AGENTS.md`, `LICENSE`, and where the repo has
  them `ROADMAP.md`, `ARCHITECTURE.md`, `DESIGN.md` and a `SECURITY.md` for
  what is particular to the repo (the default is in `khelias/.github`).
- Everything else under `docs/`, new files in lowercase kebab-case,
  decisions in `docs/decisions/` with the number width the repo started
  with.
- Every doc is linked from the README, `AGENTS.md` or another doc.
- No Mermaid: a table or text, and a hand-laid SVG for a picture.

## Writing a repo's AGENTS.md

A repo's `AGENTS.md` opens with a pointer to the root `AGENTS.md`, so a
session started inside the repo still finds the workspace rules. It holds
only what is particular to the repo (a path, an exemption, a check, a
deviation) and cites an estate ADR as estate ADR-NNN with a link instead of
copying its rule.

## What GitHub shows

- `repos/repos.yaml` holds each repo's `description:` (one sentence, no full
  stop), `homepage:`, `topics:` and `visibility:`.
- A table in `scripts/docs-check.py` holds the same for the three public
  repos not cloned into `repos/` (khe-workspace, khelias, `.github`).
- Wiki and projects are off; a public repo has private vulnerability
  reporting on.
- `python3 scripts/docs-check.py --meta` reports any difference, each line
  with the `gh` command that fixes it.
