---
name: eesti-keel
description: ALWAYS invoke before writing or changing an Estonian text that people read, in any repo - a page's or app's string, a game's instruction, a button, an aria-label, a meta description, a mail, a printed rule, a story's page - and before calling such a change done; also when the operator says a text is stiff, odd or a "otsetõlge", and for an Estonian language audit. Holds how to write it so that it is not English in Estonian words, the traps found on our own pages, and how to check a doubt in the EKI dictionary before calling a word wrong. Not for chat replies, commits or docs in English.
---

# Eesti keel

Literal translations slip in because the English line is written first, or thought first, and then
filled with Estonian words. A spellchecker passes them: every word is right, the sentence is not.

## Write

1. Say to yourself what the reader has to know or do here, close the English line, and write the
   Estonian one. Then the English one from the same thought. Neither is a translation of the other.
2. Read it as if to someone in the kitchen. If nobody would say it, start again from step 1; do not
   polish the sentence you have.
3. One point per string, in plain words, `sina` to the reader. No long dash.

## Traps from our own pages

| Slipped in | Right | Why |
|---|---|---|
| `Unejutud, ette loetud` | `Etteloetud unejutud` | English puts it after the noun ("stories, read aloud") |
| `otsitavad näo järgi` | `otsida saab näo järgi` | "searchable by": Estonian takes a verb |
| `Meie viisil, teiste kõrval, tuleb ...` | `Kui see töötab nagu meil, ...` | a sentence opening without a verb |
| `film on sulle juba mänginud` | `oled filmi juba näinud` | "has played for you" |
| `Pulti austatakse nii kaua` | `Puldi valik kehtib` | "is respected for": say what happens |
| `Puuduta, ja ta tormab edasi!` | `Puuduta, siis tormab ta edasi!` | "Tap, and he ...": after a command `siis`; no comma before `ja` |
| `saab temast kolm` | `saab temast kolm palli` | a bare number wants its noun |
| `pea kohal mull`, `nimega nägu`, `aknalaud` | `jutumull`, `nimega külg`, `laud akna all` | one English word, another Estonian one (bubble, face, window table) |
| `Laste seade` | `Laste režiim` | "setting" is not `seade`, a device |
| `soovin muutust` | `soovin muudatust` | `muudatus` is made, `muutus` happens |
| `mõtleb plaani`, `lõikame serva kohalt` | `mõtleb plaani välja`, `lõikame ... ära` | the verb lost its `välja`, `ära`, `läbi` |
| `Nord Pool andmed`, `NVR ketas` | `Nord Pooli andmed`, `NVR-i ketas` | a name before a noun is in the genitive |
| `beacon`, `Check-in`, `BattleLearni` | an Estonian word | left in English |

## Before it is done

- **Numbers.** Every string with a number is read with 0, 1 and 2: `1 minut`, `2 minutit`; the English
  `1 minute` too. `kumbki` is for exactly two, `igaüks` for more.
- **Strings put together.** Read the finished sentence on the page, not the pieces in the file.
- **Both languages say the same.** A change to one is made in the other in the same commit.
- **Copies.** Search all of the repo for the old wording: tests, translation tables keyed by the Estonian
  text (khe-home-assistant `scripts/dashboard_demo_en.py`), generated and published files.
- **The meaning stays.** Read the new line against the old one and the English: a dropped `umbes` had turned an
  estimate into a promise, a split sentence had moved a limit from one machine to both.
- **One name per thing** on a site: `rg` how the other strings call it (`tähti`, not `tärne`).
- **A blind read** of more than about ten new strings, or any for a public page: a new subagent gets only the Estonian
  strings and where each one stands, not the English, the diff or a suspicion, and says which sound translated.
  For a public page Gemini reads the same strings beside it (the `second-model` skill); where it cannot, the
  report says so. They suspect, the next section decides.

## Check a doubt before calling it wrong

A reviewer, human or model, is also wrong: of 121 findings in the 2026-12-29 audit some were good
Estonian. Look the word up in ÕS (EKI); the example sentences show which case it takes:

```bash
eki() { curl -sL -m 20 -G --data-urlencode "Q=$1" "https://arhiiv.eki.ee/dict/qs/index.cgi?F=M" | tr '\n' ' ' | sed -E 's/<(script|style)[^>]*>[^<]*<\/(script|style)>//g; s/<[^>]+>//g; s/[[:space:]]+/ /g; s/.*(Leitud|Päring ei andnud)/\1/; s/&copy;.*//'; echo; }; eki ootama
```

Right, though they were called wrong: `ootab minu järel`, `tasem` (from `tasa`), `kella 14ni` beside
`14-ni`, `38%` without a space ([EKI, Arvukirjutus](https://eki.ee/wp-content/uploads/2024/03/Arvukirjutus.pdf)). A word is changed when the dictionary or a rule says so, or when it
sounds translated and the new one is clearly better; taste alone changes nothing. A pun or a wording the
operator chose stays. Still unsure: ask the operator, with both versions.

A new trap that an audit or the operator finds goes into the table, in place of a weaker one, so that it
stays one page.
