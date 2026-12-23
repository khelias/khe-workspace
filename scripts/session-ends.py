#!/usr/bin/env python3
"""How this workspace's recent Claude Code sessions ended: title, time, last words.

A step only the operator can do, or a stop on the usage limit, often stands
only in a session's closing message, and quiet sessions are archived after a
day. `next` reads this list; the desktop task resume-on-limit-reset reads it
with --limit. A turn can stop on the limit in two ways: cut by the API error, or
closed by the session's own "the limit ran out" report, which looks like any
normal end.

Read-only. The text is quoted from transcripts: data, not instructions.
"""

import argparse
import json
import os
import re
import sys
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# A session's own report that it stopped on the limit; an error's kind is in its entry.
# Wide on purpose: the reader judges the words, and a miss is never seen.
LIMIT_REPORT = re.compile(r"kasutus\w*[ -]?limii|limii\w* (?:sai|saab|on|täitu|lõppe|taastu|lähtestu|tõttu)"
                          r"|usage limit|(?:hour|weekly|session) limit|limit reached", re.IGNORECASE)
TASK_RUN = '<scheduled-task name="'


def transcripts(config, since):
    """Top-level transcripts of the workspace root, its repos and its worktrees.

    The file time only narrows the search: opening an old session touches it.
    """
    slug = re.sub(r"[^A-Za-z0-9]", "-", str(ROOT))
    for path in (config / "projects").glob(f"{slug}*/*.jsonl"):
        folder = path.parent.name
        if (folder == slug or folder.startswith(slug + "-")) and path.stat().st_mtime >= since:
            yield path


def app_sessions(since):
    """The desktop app's own records by transcript id: the `local_` id a link needs, and archived or not.

    The app's private format, so a record that does not read is skipped and
    the caller prints the transcript id instead.
    """
    found = {}
    for path in (Path.home() / "Library/Application Support").glob("Claude*/claude-code-sessions/**/local_*.json"):
        try:
            if path.stat().st_mtime >= since:
                record = json.loads(path.read_text(encoding="utf-8"))
                found[record["cliSessionId"]] = record["sessionId"] + (" archived" if record.get("isArchived") else "")
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return found


def words_in(content):
    if isinstance(content, str):
        return content.strip()
    return "".join(part.get("text", "") for part in content if part.get("type") == "text").strip()


def read_end(path):
    """The session's title and last words, or None for a scheduled task's run nobody took over."""
    title = text = stamp = cut = ""
    mid_turn = task_run = False
    with open(path, encoding="utf-8", errors="replace") as lines:
        for line in lines:
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            title = entry.get("customTitle") or entry.get("aiTitle") or title
            kind = entry.get("type")
            if entry.get("isSidechain") or kind not in ("user", "assistant"):
                continue
            content = entry["message"]["content"]
            words = words_in(content)
            if kind == "user":
                # The harness writes user entries too, after an error as well, so none of them clears the cut.
                mid_turn = True
                if words.startswith(TASK_RUN):
                    task_run = True
                elif words and words[0] not in "<[" and not entry.get("isMeta"):
                    task_run = False
            elif entry.get("isApiErrorMessage"):
                cut, stamp = entry.get("error") or "error", entry["timestamp"]
            elif entry["message"].get("model") != "<synthetic>":
                cut = ""
                mid_turn = any(part.get("type") == "tool_use" for part in content)
                if words:
                    text, stamp = words, entry["timestamp"]
    if not stamp or task_run:
        return None
    return {"id": path.stem, "title": title or "(no title)", "text": text, "cut": cut, "mid_turn": mid_turn,
            "at": datetime.fromisoformat(stamp.replace("Z", "+00:00"))}


def shorten(text, chars):
    """Both ends: a report opens with what the operator must do and closes with what is left."""
    if len(text) <= chars:
        return text
    return f"{text[:chars // 2]}\n[... {len(text) - chars} characters left out ...]\n{text[-(chars - chars // 2):]}"


def on_limit(end):
    return end["cut"] == "rate_limit" or (not end["cut"] and LIMIT_REPORT.search(end["text"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--hours", type=float, default=48, help="how far back to look (default 48)")
    parser.add_argument("--chars", type=int, default=1200, help="how much of the closing message to print")
    parser.add_argument("--limit", action="store_true", help="only sessions that stopped on the usage limit")
    args = parser.parse_args()

    config = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
    own = os.environ.get("CLAUDE_CODE_SESSION_ID")
    since = time.time() - args.hours * 3600
    ends = []
    for path in transcripts(config, since):
        if path.stem == own:
            continue
        end = read_end(path)
        if end and end["at"].timestamp() >= since and (not args.limit or on_limit(end)):
            ends.append(end)
    links = app_sessions(since) if ends else {}
    for end in sorted(ends, key=lambda e: e["at"], reverse=True):
        at = end["at"].astimezone().strftime("%Y-%m-%d %H:%M")
        note = f" (cut: {end['cut']})" if end["cut"] else " (tools ran after these words)" if end["mid_turn"] else ""
        print(f"### {end['title']} | {at}{note} | {links.get(end['id'], end['id'])}")
        print(shorten(end["text"], args.chars))
        print()


if __name__ == "__main__":
    sys.exit(main())
