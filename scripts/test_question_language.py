#!/usr/bin/env python3
"""Tests for .claude/hooks/question-language.py, run as the hook runs it."""

import json
import subprocess
import sys
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parent.parent / ".claude/hooks/question-language.py"


def run(question, *descriptions):
    options = [{"label": "Jah", "description": text} for text in descriptions]
    payload = {"tool_input": {"questions": [{"question": question, "options": options}]}}
    return subprocess.run([sys.executable, str(HOOK)], input=json.dumps(payload),
                          capture_output=True, text=True)


class QuestionLanguage(unittest.TestCase):
    def test_english_question_is_refused(self):
        for text in ("How much time do you have for the next piece of work?",
                     "What should the research on the idea mainly answer?"):
            result = run(text)
            self.assertEqual(result.returncode, 2, text)
            self.assertIn("Estonian", result.stderr)

    def test_an_unquoted_english_name_is_refused_with_the_way_past_it(self):
        self.assertIn("in quotes", run("Paneme Heart of the Valley tapeediks?").stderr)

    def test_english_description_under_an_estonian_question_is_refused(self):
        self.assertEqual(run("Kas teeme nii?", "I pull main before each push to the repo").returncode, 2)

    def test_estonian_passes_without_estonian_letters_or_with_english_names(self):
        for text in ("Kas alustan kohe?",
                     "Kas liidan PR #21 main'i, kui CI on roheline?",
                     'Paneme "Heart of the Valley" tapeediks?',
                     "Paneme „Heart of the Valley“ tapeediks?",
                     "Millise teenusega Worker kinnituskirja saadab: Resend or Postmark for the send?"):
            self.assertEqual(run(text, "Teen selle kohe.").returncode, 0, text)

    def test_unreadable_input_passes(self):
        for raw in ("", "[]", '{"tool_input": {"questions": "text"}}', '{"tool_input": {"questions": [null]}}'):
            result = subprocess.run([sys.executable, str(HOOK)], input=raw, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, raw)


if __name__ == "__main__":
    unittest.main()
