#!/usr/bin/env python3
"""Tests for scripts/morning-note.py: which cards the note names."""

import datetime
import importlib.util
import re
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import cards  # noqa: E402

spec = importlib.util.spec_from_file_location("morning_note", HERE / "morning-note.py")
mn = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mn)

NOW = datetime.datetime(2026, 12, 31, 8, 30, tzinfo=mn.HOME)
SINCE = mn.evening_before(NOW)
NIGHT = "Tehas 2026-12-30: #1 valmis. Kulu kokku 18.53 $."


def card(number, note="", status=cards.QUEUED, yours=True, blocked=(), wait=""):
    return cards.Card({
        "number": number, "title": f"Töö {number}", "state": "OPEN", "updatedAt": "2026-12-01T00:00:00Z", "status": {"name": status},
        "body": cards.with_block("Vaata, 5 min\n", work=wait and f"{cards.WAIT} {wait}", note=note),
        "labels": {"nodes": []}, "assignees": {"nodes": [{"login": cards.OPERATOR}] if yours else []},
        "blockedBy": {"nodes": [{"number": n, "state": "OPEN"} for n in blocked]}})


class Note(unittest.TestCase):
    def test_a_night_with_work(self):
        some = [
            card(mn.FACTORY_CARD, NIGHT),
            card(1, "Tehas: ootab", cards.REVIEW),
            card(2, "Vana", cards.REVIEW),
            card(3),
            card(4, status=cards.PAUSED, yours=False, wait=f"2026-12-31 {cards.YOUR_TURN}"),
            card(5, status=cards.PAUSED, yours=False, wait=f"2027-01-05 {cards.YOUR_TURN}"),
            card(6),
            card(10),
            card(7, yours=False, blocked=[6]),
            card(8, yours=False),
        ]
        said = mn.note(some, [(9, "Sild")], {3, 10}, SINCE, NOW)
        self.assertIn("1 valmis, 1 vaatamiseks", said)
        self.assertIn("(18,53 $)", said)
        named = [int(n) for n in re.findall(r"issues/(\d+)\)", said)]
        # Done, to look at, new or due today, and the one that others wait for.
        self.assertEqual(named, [9, 1, 4, 3, 10, 6])
        self.assertIn("ootab sind 7 kaarti", said)

    def test_a_quiet_night_is_told_apart_from_one_that_did_not_run(self):
        ran = mn.note([card(mn.FACTORY_CARD, NIGHT)], [], set(), SINCE, NOW)
        old = mn.note([card(mn.FACTORY_CARD, NIGHT.replace("30:", "29:"))], [], set(), SINCE, NOW)
        self.assertNotEqual(ran, old)
        self.assertIn("ei töötanud", old)

    def test_a_long_list_is_cut_and_counted(self):
        said = mn.note([card(n, "Tehas: x", cards.REVIEW) for n in range(1, 9)], [], set(), SINCE, NOW)
        self.assertEqual(said.count("/issues/"), mn.SHOWN)
        self.assertIn("veel 3", said)

    def test_finished_takes_the_factorys_cards_of_this_night(self):
        def closed(title, at, note, why="completed"):
            return {"number": 1, "state_reason": why, "title": title, "closed_at": at, "body": cards.with_block("x", note=note)}
        answer = [closed("B", "2026-12-31T01:00:00Z", "Tehas: b"), closed("A", "2026-12-30T22:00:00Z", "Tehas: a"),
                  closed("Käsitsi", "2026-12-31T01:00:00Z", "Tehtud"), closed("Vana", "2026-12-20T01:00:00Z", "Tehas: v"),
                  closed("Ära jäetud", "2026-12-31T01:00:00Z", "Tehas: liiga suur", "not_planned")]
        with mock.patch.object(cards, "api", lambda *_: answer):
            self.assertEqual([title for _, title in mn.finished(SINCE)], ["A", "B"])

    def test_handed_reads_every_page(self):
        def page(number, at, more, freed=None):
            events = [{"createdAt": at}] if at else []
            return {"issues": {"nodes": [{"number": number, "timelineItems": {"nodes": events},
                                          "blockedBy": {"nodes": [{"closedAt": freed}]}}],
                               "pageInfo": {"hasNextPage": more, "endCursor": "x"}}}
        pages = iter([page(1, "2026-12-31T01:00:00Z", True), page(2, "2026-12-01T01:00:00Z", True), page(3, None, True, "2026-12-31T02:00:00Z"),
                      page(4, "2026-12-31T05:00:00Z", False)])
        with mock.patch.object(cards, "query", lambda *_, **__: next(pages)):
            self.assertEqual(mn.handed(SINCE), {1, 3, 4})

    def test_the_biggest_blocker_is_not_told_twice(self):
        some = [card(1), card(2), card(3, yours=False, blocked=[1, 2]), card(4, yours=False, blocked=[1])]
        self.assertNotIn("issues/2)", mn.note(some, [], {1}, SINCE, NOW))

    def test_a_cards_text_is_one_short_plain_line(self):
        self.assertEqual(mn.plain("Töö](http://x)\n\n# Uus `käsk` <b>"), "Töö (http://x) # Uus käsk b")
        self.assertEqual(len(mn.plain("a" * 500)), 120)

    def test_minutes_are_added_up_from_the_jobs_of_every_private_repo(self):
        asked = []

        def gh(args, seconds):
            path = args[2]
            asked.append(path)
            if path.startswith("user/repos"):
                return "me/a\nme/b\n"
            if "/jobs?" in path:
                return {"1": "61\n30\n", "2": "0\n", "3": ""}[path.split("/")[5]]
            return "1\n2\n" if path.startswith("repos/me/a/") else "3\n"
        with mock.patch.object(cards, "gh", gh):
            self.assertEqual(mn.minutes_used(NOW), 4)
        self.assertEqual(sum("created=>=2026-12-01" in path for path in asked), 2)

    def test_one_failed_call_is_tried_again(self):
        answers = [cards.ApiError("HTTP 502"), "me/a\n", "1\n", "61\n"]
        with mock.patch.object(cards, "gh", side_effect=answers), mock.patch.object(mn.time, "sleep"):
            self.assertEqual(mn.minutes_used(NOW), 2)

    def test_minutes_are_told_when_low_or_not_counted(self):
        def line(**answer):
            with mock.patch.object(mn, "minutes_used", **answer), mock.patch.object(mn.sys, "stderr"):
                return mn.minutes_line(NOW)
        self.assertEqual(line(return_value=mn.WARN_MINUTES - 1), "")
        self.assertIn("umbes 1500", line(return_value=mn.WARN_MINUTES))
        self.assertIn("otsas", line(return_value=1989))
        self.assertIn("ei õnnestunud", line(side_effect=cards.Unreachable("x")))
        self.assertIn("umbes 1500", mn.note([], [], set(), SINCE, NOW, "umbes 1500"))

    def opened(self, shows):
        """What tmux was asked, and whether the push was seen, when the session's screen shows `shows`."""
        asked = []

        def run(words, **_):
            asked.append(words[len(mn.TMUX):])
            out = {"list-sessions": "hommik-2026-12-29\nhommik-2026-12-30\nhommik-2026-12-31\n", "capture-pane": shows}
            return subprocess.CompletedProcess(words, 0, out.get(asked[-1][0], ""), "")
        with mock.patch.object(mn.subprocess, "run", run), mock.patch.object(mn.time, "sleep"), \
                mock.patch.object(mn.time, "monotonic", iter(range(0, 9999, 60)).__next__):
            return asked, mn.open_session("Töö $(date); `id`", NOW)

    def test_yesterdays_session_stays_and_older_ones_close(self):
        asked, seen = self.opened("Terminal and mobile notification sent.")
        self.assertTrue(seen)
        self.assertEqual([a[-1] for a in asked if a[0] == "kill-session"], ["=hommik-2026-12-29", "=hommik-2026-12-31"])
        new = next(a for a in asked if a[0] == "new-session")
        self.assertIn("Hommik 31.12", new)
        self.assertTrue(new[-1].endswith("Töö $(date); `id`"))

    def test_no_push_is_told(self):
        for shows in ("Please log in", "Terminal notification sent. Mobile push not sent (Remote Control inactive)."):
            self.assertFalse(self.opened(shows)[1])

    def test_a_claude_that_died_can_be_tried_again(self):
        def run(words, check=False, **_):
            if words[len(mn.TMUX)] == "has-session" and check:
                raise subprocess.CalledProcessError(1, words)
            return subprocess.CompletedProcess(words, 0, "", "")
        with mock.patch.object(mn.subprocess, "run", run), mock.patch.object(mn.time, "sleep"):
            self.assertRaises(subprocess.CalledProcessError, mn.open_session, "x", NOW)


if __name__ == "__main__":
    unittest.main()
