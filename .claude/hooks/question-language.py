#!/usr/bin/env python3
"""PreToolUse on AskUserQuestion: refuse a question card written in English.

The operator reads Estonian (AGENTS.md, Communication). 52 of 2,185 card
questions up to 2026-12-22 were in English, mostly in sessions started from an
English brief.
Refuses only text that has English function words and no sign of Estonian, so a
name, a command or an Estonian sentence full of product names passes. A word of
both languages ("on", "me", "need") is in neither list. Anything
unreadable passes: a missed card is cheaper than a blocked one.
"""
import json
import re
import sys

ENGLISH = set("the is are was which what should how do does did to of and for in this that "
              "with you your it or from now not be can an if".split())
ESTONIAN = set("ja ei kas mis mida kui see seda ka või kuidas kumb kumba milline millise "
               "millised teeme teen tuleb saab jääb jätan oma nii et siis ning aga kus kuhu "
               "millal kes keda miks mitu palju selle sinu mul sul ma sa nüüd praegu "
               "läheb uus vana kohe pole".split())


def is_english(text):
    """True for a sentence in English, False for Estonian or too little to tell."""
    text = re.sub(r"`[^`]*`|\"[^\"]*\"|„[^“”]*[“”]|https?://\S+", " ", text.lower())
    if re.search(r"[õäöü]", text):
        return False
    words = re.findall(r"[a-zšž]+", text)
    return sum(w in ENGLISH for w in words) >= 2 and not any(w in ESTONIAN for w in words)


def card_texts(questions):
    """Every question and option description on the card."""
    for question in questions:
        yield question.get("question", "")
        for option in question.get("options") or []:
            yield option.get("description", "")


def main():
    try:
        questions = json.load(sys.stdin)["tool_input"]["questions"]
        found = next(filter(is_english, card_texts(questions)), None)
    except (ValueError, KeyError, TypeError, AttributeError):
        return 0
    if found is None:
        return 0
    print("Ask the operator in Estonian: send the same card again with every question, label "
          f"and description translated, and any English name in quotes. In English now: {found[:120]}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
