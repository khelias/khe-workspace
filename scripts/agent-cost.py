#!/usr/bin/env python3
"""What the agents' work on the estate would cost at Claude's API prices, for khe-architecture's metrics/agent-cost.json (estate ADR-044).

  scripts/agent-cost.py <the committed agent-cost.json> > <new file>

Every assistant message and advisor call in the workspace's Claude Code transcripts from SINCE on is priced once, by the table in
plan-cost.sh, and summed by month (SINCE is the first month whose every day with a commit has transcripts and which had steady work).
Beside it stand the month's changes: commits on the repos' main branches (excluding khe-meta's plans and notes), without merges and
bots, as last fetched. Run it on the laptop: it reads agent-vm's transcripts over ssh into a temporary folder. The desktop PC's are
not counted. A month keeps the larger of its new and its committed dollars, since old transcripts go. Exits non-zero if any message
from SINCE on lacks a price row. The parts and the median are from the plans' **Cost:** lines, which the retro writes. Whole dollars
and no names. Read-only, standard library only.
"""
import datetime
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

os.environ["PYTHONDONTWRITEBYTECODE"] = "1"
sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent
SINCE = "2026-09-01"
# GNU tar exits 1 on "file changed as we read it" when a live session appends; accept 1, still fail on cd/tar 2 or ssh 255.
AGENT_VM = [
    "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "khe@agent-vm",
    "cd .claude/projects || exit 2; tar -cz -- ./-home-khe-khe*; s=$?; [ $s -eq 1 ] && exit 0; exit $s",
]
_PLAN_COST = (ROOT / "scripts/plan-cost.sh").read_text(encoding="utf-8")
PRICES = {row[0]: row[1:] for row in json.loads(re.search(r"^prices='(\[.*?^\])'", _PLAN_COST, re.S | re.M)[1])}
SEARCH = float(re.search(r"^search_price=([\d.]+)", _PLAN_COST, re.M)[1])
# The buckets of a Cost line, as the page tells them.
PARTS = {"plan": ["plan"], "work": ["work"], "reviews": ["plan review", "plan check", "code review", "security review"], "simplify": ["simplify"], "other": ["retro", "other"]}
USAGE_KEYS = ("input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")


def price(usage, model):
    """As price() in plan-cost.sh, or None for a call it does not price."""
    read, new, out = (usage.get(key) or 0 for key in ("cache_read_input_tokens", "input_tokens", "output_tokens"))
    made = usage.get("cache_creation") or {}
    hour, short = made.get("ephemeral_1h_input_tokens") or 0, made.get("ephemeral_5m_input_tokens")
    if short is None:
        short = (usage.get("cache_creation_input_tokens") or 0) - hour
    model = re.sub(r"-\d{8}$", "", model)
    if model == "claude-haiku-5-5" and read + new + hour + short > 100_000:
        model += ">100k"
    if model not in PRICES or (usage.get("speed") or "standard") != "standard":
        return None
    a_new, a_short, a_hour, a_read, a_out = PRICES[model]
    tokens = new * a_new + short * a_short + hour * a_hour + read * a_read + out * a_out
    searches = (usage.get("server_tool_use") or {}).get("web_search_requests") or 0
    return (tokens / 1e6 + searches * SEARCH) * (1.1 if usage.get("inference_geo") == "us" else 1)


def message_price(usage, model):
    """Price an assistant message plus any advisor_message iterations; None if any part is unpriced."""
    parts = [price(usage, model)]
    for item in usage.get("iterations") or ():
        if isinstance(item, dict) and item.get("type") == "advisor_message":
            parts.append(price(item, item.get("model") or "unknown"))
    return None if any(cost is None for cost in parts) else sum(parts)


def messages(path):
    """{message id: (its day, its price)} of one transcript from SINCE on, each id once."""
    found = {}
    with open(path, encoding="utf-8", errors="replace") as lines:
        for number, line in enumerate(lines):
            if '"usage"' not in line:
                continue
            try:
                row = json.loads(line)
            except ValueError:  # the last line of a session still running
                continue
            day = (row.get("timestamp") or "")[:10]
            if day < SINCE:
                continue
            message = row.get("message") or {}
            usage = message.get("usage")
            if row.get("type") != "assistant" or not isinstance(usage, dict) or message.get("model") in (None, "<synthetic>"):
                continue
            if not any(usage.get(key) for key in USAGE_KEYS):
                continue
            found.setdefault(message.get("id") or f"{path}:{number}", (day, message_price(usage, message["model"])))
    return found


def changes():
    """Commits by month across product and workspace repos (excluding khe-meta), each once."""
    seen = {}
    repos = [ROOT, *(path.parent for path in ROOT.glob("repos/*/.git") if path.is_dir() and path.parent.name != "khe-meta")]
    for repo in repos:
        log = subprocess.run(["git", "-C", str(repo), "log", "origin/main", "--no-merges", f"--since={SINCE}T00:00", "--format=%H%x09%as%x09%an"], capture_output=True, text=True, check=True).stdout
        for commit, day, author in (line.split("\t") for line in log.splitlines()):
            if day >= SINCE and not author.endswith("[bot]"):
                seen[commit] = day[:7]
    return Counter(seen.values())


def months(kept):
    every, spent, unpriced = {}, Counter(), 0
    with tempfile.TemporaryDirectory() as copied, ProcessPoolExecutor() as pool:
        subprocess.run(["tar", "-xz", "-C", copied], input=subprocess.run(AGENT_VM, stdout=subprocess.PIPE, check=True).stdout, check=True)
        workspace = re.sub("[^A-Za-z0-9]", "-", str(ROOT))
        transcripts = [*Path.home().glob(f".claude*/projects/{workspace}*/**/*.jsonl"), *Path(copied).glob("**/*.jsonl")]
        for found in pool.map(messages, map(str, transcripts), chunksize=20):
            for key, value in found.items():
                every.setdefault(key, value)
    for day, cost in every.values():
        if cost is None:
            unpriced += 1
        else:
            spent[day[:7]] += cost
    if unpriced:
        sys.exit(f"agent-cost: {unpriced} messages since {SINCE} have no price in plan-cost.sh")
    made = changes()
    return {month: {"dollars": max(round(spent[month]), kept.get(month, {}).get("dollars", 0)), "changes": made[month]} for month in sorted({*spent, *kept})}


def plans():
    totals, parts = [], Counter()
    for path in sorted((ROOT / "repos/khe-meta/plans").glob("*.md")):
        runs = [dict(re.findall(r"([a-z][a-z ]*) \$([\d.]+)", line)) for line in re.findall(r"^\*\*Cost:\*\* (.*)$", path.read_text(encoding="utf-8"), re.M)]
        if total := sum(float(run.get("total", 0)) for run in runs):
            totals.append(total)
            for part, buckets in PARTS.items():
                parts[part] += sum(float(run.get(bucket, 0)) for run in runs for bucket in buckets)
    return {"plans": len(totals), "medianPlan": round(statistics.median(totals)), "parts": {part: round(parts[part]) for part in PARTS}}


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: agent-cost.py <the committed agent-cost.json>")
    committed = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    print(json.dumps({"since": SINCE, "until": str(datetime.date.today()), "months": months(committed.get("months", {})), **plans()}, indent=2))
