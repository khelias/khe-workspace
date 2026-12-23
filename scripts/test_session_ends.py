#!/usr/bin/env python3
"""Tests for scripts/session-ends.py, run against made-up transcripts."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "session-ends.py"
SLUG = re.sub(r"[^A-Za-z0-9]", "-", str(SCRIPT.parent.parent))


def said(text, hours_ago=1, model="claude", tool=False, **more):
    at = datetime.now(timezone.utc) - timedelta(hours=hours_ago)
    return {"type": "assistant", "timestamp": at.strftime("%Y-%m-%dT%H:%M:%S.000Z"),
            "message": {"model": model, "content": [{"type": "text", "text": text}] + [{"type": "tool_use"}] * tool},
            **more}


def typed(text):
    return {"type": "user", "message": {"content": text}}


def limit_error():
    return said("You've hit your 5-hour limit · resets 3:10am", isApiErrorMessage=True, error="rate_limit")


class SessionEnds(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.config = Path(folder.name)

    def session(self, name, *entries, folder=SLUG):
        path = self.config / "projects" / folder / f"{name}.jsonl"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("".join(json.dumps(entry) + "\n" for entry in entries))

    def run_script(self, *args):
        env = {**os.environ, "CLAUDE_CONFIG_DIR": str(self.config), "CLAUDE_CODE_SESSION_ID": "own",
               "HOME": str(self.config)}
        result = subprocess.run([sys.executable, str(SCRIPT), *args], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_prints_the_title_and_the_last_words(self):
        self.session("a", {"type": "ai-title", "aiTitle": "Häired"}, said("Esimene."), said("Lisa monitor."))
        out = self.run_script()
        self.assertIn("### Häired |", out)
        self.assertIn("Lisa monitor.", out)
        self.assertNotIn("Esimene.", out)

    def test_leaves_out_itself_task_runs_side_chains_and_other_projects(self):
        self.session("own", said("mina ise"))
        self.session("task", typed('<scheduled-task name="x" file="y">'), said("ülesande jooks"))
        self.session("side", said("päris lõpp"), said("alamagent", isSidechain=True))
        self.session("other", said("teine projekt"), folder=SLUG + "x")
        out = self.run_script()
        self.assertIn("päris lõpp", out)
        for text in ("mina ise", "ülesande jooks", "alamagent", "teine projekt"):
            self.assertNotIn(text, out)

    def test_an_old_end_in_a_touched_file_is_left_out(self):
        self.session("old", said("ammu tehtud", hours_ago=100))
        self.assertEqual(self.run_script("--hours", "48"), "")

    def test_limit_finds_both_ways_of_stopping_and_nothing_else(self):
        self.session("report", said("Kasutuslimiit sai täis, seega jääb töö siin pooleli."))
        self.session("error", said("Poolik töö."), limit_error())
        self.session("resumed", limit_error(), typed("Jätka"), said("Valmis."))
        self.session("noted", said("Ootan."), limit_error(), typed("<task-notification>"),
                     said("No response requested.", model="<synthetic>"))
        self.session("done", said("Tehtud ja üleval."))
        out = self.run_script("--limit")
        self.assertEqual(out.count("### "), 3)
        self.assertEqual(out.count("(cut: rate_limit)"), 2)
        self.assertIn("Poolik töö.", out)
        self.assertNotIn("Tehtud", out)

    def test_the_apps_record_gives_the_link_and_a_broken_one_is_skipped(self):
        records = self.config / "Library/Application Support/Claude-x/claude-code-sessions/a/b"
        records.mkdir(parents=True)
        (records / "local_1.json").write_text('{"cliSessionId": "a", "sessionId": "local_1", "isArchived": true}')
        (records / "local_2.json").write_text("[]")
        self.session("a", said("Esimene."))
        self.session("b", said("Teine."))
        out = self.run_script()
        self.assertIn("| local_1 archived\n", out)
        self.assertIn("| b\n", out)

    def test_a_task_run_the_operator_took_over_is_listed(self):
        self.session("task", typed('<scheduled-task name="x" file="y">'), said("Nimekiri."),
                     typed("jätka esimesega"), said("Pooleli."))
        self.assertIn("Pooleli.", self.run_script())

    def test_words_with_a_tool_call_after_them_are_marked(self):
        self.session("waits", said("Ehitan.", tool=True))
        self.session("busy", said("Vaatan üle."), typed([{"type": "tool_result"}]))
        self.assertEqual(self.run_script().count("(tools ran after these words)"), 2)

    def test_a_long_message_keeps_both_ends_and_says_so(self):
        self.session("long", said("ALGUS " + "x" * 3000 + " LÕPP"))
        out = self.run_script()
        for text in ("ALGUS", "characters left out", "LÕPP"):
            self.assertIn(text, out)


if __name__ == "__main__":
    unittest.main()
