#!/usr/bin/env python3
"""Work cards: GitHub issues in khe-meta, the one record of what is open and
whose turn it is (estate ADR-057). A plan says how; its card says where it
stands. This file is the only home of the label names.

  cards.py new "<title>" --first "<what is wanted, how long>" [--repo <name>]...
           [--plan <name>] [--parent <n>] [--step "<text>"]... [--text "<more>"]
           [--blocked-by <n>]... [--agent] [--yours]
  cards.py start <n> <laptop|agent-vm|windows> <repo>... [--anyway "<why>"]
                                         an agent works on it now
  cards.py tick <n> <step number>...
  cards.py note <n> "<where it stands>"
  cards.py yours <n> "<what the operator does, how long>"
  cards.py review <n> "<what to look at>"
  cards.py pause <n> "<until what>"
  cards.py stop <n>                      back to the queue, or a dead session's card cleared
  cards.py done <n> [--anyway "<why with steps left>"] [--dropped]
  cards.py list | running | check | gate | labels

Title and first line are plain Estonian, since the operator reads them on the
phone. Agent and operator share an account, so progress goes in the body and a
comment is always the operator's word. Only the operator adds NIGHT.

Needs gh signed in; on the Mac run it outside the sandbox. Exit 0 done,
1 refused, 3 GitHub not reached, 4 gh missing or not signed in, 5 other error.
Tests: python3 scripts/test_cards.py
"""

import argparse
import datetime
import functools
import json
import re
import subprocess
import sys
from pathlib import Path

REPO = "khelias/khe-meta"
OPERATOR = "khelias"
ROOT = Path(__file__).resolve().parent.parent
MACHINES = ("laptop", "agent-vm", "windows")
QUIET_HOURS = 6
REVIEW_DAYS = 7
GH_SECONDS = 5
MAX_LINES = 20

RUNNING, REVIEW, PAUSED = "töös", "vaata üle", "pausil"
AGENT, NIGHT = "agent saab ise", "öösel"
STATES = (RUNNING, REVIEW, PAUSED)
LABELS = {
    RUNNING: ("0E8A16", "Agent teeb seda praegu"),
    REVIEW: ("FBCA04", "Valmis, ootab sinu pilku"),
    PAUSED: ("BFBFBF", "Kõrvale pandud, kaardil on kirjas, mis ajani"),
    AGENT: ("1D76DB", "Agent võib üksi lõpuni teha"),
    NIGHT: ("5319E7", "Öine agent võib võtta; selle paned ainult sina"),
}
REPO_COLOUR = "EDEDED"

PLAN_URL = f"https://github.com/{REPO}/blob/main/plans/"
PLAN_RE = re.compile(re.escape(f"[Plaan]({PLAN_URL}") + r"([A-Za-z0-9_-][A-Za-z0-9._-]*)\.md")
BLOCK_RE = re.compile(r"\n*<!-- seis -->\n(.*?)\n<!-- /seis -->", re.S)
WORK_RE = re.compile(
    r"^\*\*Töös:\*\* (laptop|agent-vm|windows) (\d{4}-\d{2}-\d{2})((?: [a-z0-9-]{1,40})+)$", re.M
)
STEP_RE = re.compile(r"^- \[( |x)\] (.*)$", re.M)
STATUS_RE = re.compile(r"^(?:- )?\**Status:?\**:?[ \t]*(\w*)", re.M | re.I)
WISH = "**Töö:** "
# GraphQL and not `gh issue --json`, whose blockedBy needs a gh newer than Debian's.
FIELDS = """number title body state updatedAt labels(first: 50) { nodes { name } }
  assignees(first: 10) { nodes { login } } blockedBy(first: 50) { nodes { number state } }"""
LIST = """query($owner: String!, $name: String!, $labels: [String!], $after: String) {
  repository(owner: $owner, name: $name) { issues(first: 100, after: $after, states: OPEN, labels: $labels) {
    pageInfo { hasNextPage endCursor } nodes { %s } } } }""" % FIELDS
ONE = """query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { issue(number: $number) { %s } } }""" % FIELDS


class Refused(Exception):
    code = 1


class Unreachable(Exception):
    code = 3


class NoLogin(Exception):
    code = 4


class ApiError(Exception):
    code = 5


def gh(args, payload=None):
    """gh's output. Every failure raises, so none reads as "no cards"."""
    try:
        done = subprocess.run(
            ["gh", *args],
            input=None if payload is None else json.dumps(payload),
            stdin=subprocess.DEVNULL if payload is None else None,
            capture_output=True,
            encoding="utf-8",
            timeout=GH_SECONDS,
        )
    except FileNotFoundError:
        raise NoLogin("gh is not installed; install it and run `gh auth login`") from None
    except subprocess.TimeoutExpired:
        raise Unreachable(f"GitHub did not answer in {GH_SECONDS} s") from None
    if done.returncode == 0:
        return done.stdout
    said = " ".join(done.stderr.split())[:300]
    if done.returncode == 4 or re.search(r"HTTP 401|gh auth login", said):
        raise NoLogin(f"gh is not signed in; run `gh auth login` ({said})")
    if re.search(r"HTTP 5\d\d|error connecting|dial tcp|no such host|timeout|deadline exceeded|connection (re|lost)|\bEOF\b|TLS handshake|x509", said, re.I):
        raise Unreachable(f"GitHub not reached ({said})")
    raise ApiError(f"gh {' '.join(args[:3])} failed: {said or 'no message'}")


def api(method, path, payload=None):
    args = ["api", "-X", method, f"repos/{REPO}/{path}"]
    if payload is not None:
        args += ["--input", "-"]
    out = gh(args, payload)
    return json.loads(out) if out.strip() else None


def query(text, **variables):
    owner, name = REPO.split("/")
    out = json.loads(gh(["api", "graphql", "--input", "-"], {"query": text, "variables": {"owner": owner, "name": name, **variables}}))
    found = (out.get("data") or {}).get("repository")
    if out.get("errors") or not found:
        raise ApiError(f"GitHub answered: {str(out.get('errors') or out)[:300]}")
    return found


class Card:
    def __init__(self, raw):
        self.number = raw["number"]
        self.title = raw["title"]
        self.body = (raw.get("body") or "").replace("\r\n", "\n")
        self.labels = [label["name"] for label in raw["labels"]["nodes"]]
        self.yours = any(a["login"] == OPERATOR for a in raw["assignees"]["nodes"])
        self.open = raw["state"] == "OPEN"
        self.updated = datetime.datetime.fromisoformat(raw["updatedAt"].replace("Z", "+00:00"))
        self.blockers = [b["number"] for b in raw["blockedBy"]["nodes"] if b["state"] == "OPEN"]

    state = property(lambda self: next((s for s in STATES if s in self.labels), None))
    first = property(lambda self: self.body.split("\n", 1)[0].strip())
    repos = property(lambda self: [n[5:] for n in self.labels if n.startswith("repo:")])
    steps = property(lambda self: STEP_RE.findall(self.body))

    @property
    def plan(self):
        found = PLAN_RE.search(self.body)
        return found.group(1) if found else None

    @property
    def work(self):
        """(machine, date, repos) of the running session, by a strict pattern."""
        block = BLOCK_RE.search(self.body)
        found = WORK_RE.search(block.group(1)) if block else None
        return (found.group(1), found.group(2), found.group(3).split()) if found else None


def open_cards(label=None):
    found, after = [], None
    while True:
        page = query(LIST, labels=[label] if label else None, after=after)["issues"]
        found += [Card(raw) for raw in page["nodes"]]
        if not page["pageInfo"]["hasNextPage"]:
            return found
        after = page["pageInfo"]["endCursor"]


def running_cards():
    return sorted((c for c in open_cards(RUNNING) if c.state == RUNNING), key=lambda c: c.number)


def card(number):
    return Card(query(ONE, number=number)["issue"])


def known_repos():
    try:
        text = (ROOT / "repos/repos.yaml").read_text(encoding="utf-8")
    except OSError as e:
        raise ApiError(f"repos/repos.yaml could not be read ({e.strerror})") from None
    return set(re.findall(r"^\s*- name:\s*(\S+)", text, re.M)) | {"khe-workspace"}


def check_repos(repos):
    unknown = sorted(set(repos) - known_repos())
    if unknown:
        raise Refused(f"not in repos/repos.yaml: {', '.join(unknown)} (the root is khe-workspace)")


def one_line(text):
    if not text.strip() or "\n" in text.strip():
        raise Refused("the first line says in one line what is wanted and how long it takes")
    return text.strip()


def with_first(body, first):
    """A new first line; what the card was made for moves under it, once."""
    first, (was, _, rest) = one_line(first), body.partition("\n")
    if f"\n{WISH}" not in body and was.strip():
        rest = f"\n{WISH}{was.strip()}\n{rest}"
    return f"{first}\n{rest}"


def with_wish(body):
    """The first line the card was made with, back in its place."""
    wish = re.search(rf"\n\n{re.escape(WISH)}(.*)(?:\n|\Z)", body)
    return wish.group(1) + "\n" + (body[: wish.start()] + "\n" + body[wish.end() :]).partition("\n")[2] if wish else body


def note_of(body):
    block = BLOCK_RE.search(body)
    lines = block.group(1).split("\n") if block else []
    return "\n".join(line for line in lines if not line.startswith("**Töös:**")).strip()


def with_block(body, work=None, note=None):
    """The body with its one progress block replaced; what is not given stays."""
    old = BLOCK_RE.search(body)
    lines = old.group(1).split("\n") if old else []
    was_work = next((line for line in lines if line.startswith("**Töös:**")), "")
    work = was_work if work is None else work
    note = note_of(body) if note is None else note.strip().replace("<!--", "").replace("-->", "")
    text = "\n".join(part for part in (work, note) if part)
    body = BLOCK_RE.sub("", body).rstrip()
    return f"{body}\n\n<!-- seis -->\n{text}\n<!-- /seis -->\n" if text else body + "\n"


def patch(c, payload):
    """Write to the card as it was read: what someone changed since is not
    overwritten, and what was written is read back."""
    now = card(c.number)
    if (now.body, now.labels, now.yours, now.open) != (c.body, c.labels, c.yours, c.open):
        raise Refused(f"#{c.number} was changed a moment ago; run the command again")
    api("PATCH", f"issues/{c.number}", payload)
    after = card(c.number)
    if (
        ("body" in payload and after.body.strip() != payload["body"].strip())
        or ("labels" in payload and set(after.labels) != set(payload["labels"]))
        or ("assignees" in payload and after.yours != bool(payload["assignees"]))
    ):
        raise ApiError(f"#{c.number} was changed by someone else at the same time; read it and try again")
    return after


def change(c, state=None, yours=False, body=None, add_repos=(), more=None):
    """The card's new state, written in one call. NIGHT goes, since the
    operator gave it to the card as it was."""
    labels = [name for name in c.labels if name not in STATES and name != NIGHT]
    labels += [f"repo:{r}" for r in add_repos if f"repo:{r}" not in labels]
    if state:
        labels.append(state)
    payload = {"labels": labels, "assignees": [OPERATOR] if yours else [], **(more or {})}
    if body is not None:
        payload["body"] = body
    return patch(c, payload)


def need_open(number):
    c = card(number)
    if not c.open:
        raise Refused(f"#{number} is closed; reopen it or make a new card")
    return c


def cmd_new(a):
    check_repos(a.repo)
    if not a.title.strip():
        raise Refused("a card needs a title")
    if a.plan and not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]*", a.plan):
        raise Refused("--plan takes the plan's file name without .md")
    parts = [one_line(a.first)]
    if a.text:
        parts.append(a.text.strip())
    if a.plan:
        parts.append(f"[Plaan]({PLAN_URL}{a.plan}.md)")
    if a.step:
        parts.append("\n".join(f"- [ ] {s.strip()}" for s in a.step))
    # Looked up first: a card must not be left behind without its blocker.
    if a.parent:
        need_open(a.parent)
    blockers = [api("GET", f"issues/{n}")["id"] for n in a.blocked_by]
    made = api(
        "POST",
        "issues",
        {
            "title": a.title.strip(),
            "body": "\n\n".join(parts) + "\n",
            "labels": [f"repo:{r}" for r in a.repo] + ([AGENT] if a.agent else []),
            "assignees": [OPERATOR] if a.yours else [],
        },
    )
    n = made["number"]
    print(f"#{n} {made['html_url']}")
    try:
        if a.parent:
            api("POST", f"issues/{a.parent}/sub_issues", {"sub_issue_id": made["id"]})
        for blocker in blockers:
            api("POST", f"issues/{n}/dependencies/blocked_by", {"issue_id": blocker})
    except (Unreachable, ApiError) as e:
        raise type(e)(f"#{n} is made, but its parent or blockers are not all linked: {e}") from None


def clash(c, repos):
    """(why the card may not run in these repos now, what to know if it may)."""
    others, notes = [o for o in running_cards() if o.number != c.number], []
    for o in others:
        shared = sorted(set(o.work[2] if o.work else o.repos) & set(repos) - {"khe-meta"})
        if not shared:
            continue
        said = f"#{o.number} runs in {', '.join(shared)} too"
        if c.plan and o.plan:
            return f"{said}, and both have a plan; ask the operator, or `stop` it if its session is gone", notes
        notes.append(f"note: {said}; use a worktree")
    return None, notes


def cmd_start(a):
    check_repos(a.repo)
    c = need_open(a.number)
    if c.blockers:
        raise Refused(f"#{c.number} waits for " + ", ".join(f"#{b}" for b in c.blockers))
    reason = (a.anyway or "").replace("<!--", "").replace("-->", "").strip()
    if c.state == RUNNING and c.work and c.work[0] != a.machine and not reason:
        raise Refused(
            f"#{c.number} already runs on {c.work[0]} since {c.work[1]}; "
            '`stop` it first, or say --anyway "<why>"'
        )
    repos = list(dict.fromkeys(((c.work[2] if c.work else []) if c.state == RUNNING else []) + a.repo))
    why, notes = clash(c, repos)
    if why:
        raise Refused(why)
    work = f"**Töös:** {a.machine} {datetime.date.today().isoformat()} {' '.join(repos)}"
    note = "\n\n".join(filter(None, [note_of(c.body), reason])) if reason else None
    try:
        after = change(c, RUNNING, body=with_block(with_wish(c.body), work=work, note=note), add_repos=repos)
        # Another session may have started its card between the look and the write.
        why = c.plan and clash(c, repos)[0]
    except (Unreachable, ApiError) as e:
        raise type(e)(f"#{c.number} may be running now; `start` it again, or `stop` it: {e}") from None
    if why:
        patch(after, {"body": c.body, "labels": c.labels, "assignees": [OPERATOR] if c.yours else []})
        raise Refused(why)
    print("\n".join([*notes, f"#{c.number} runs: {c.title}"]))


def cmd_tick(a):
    c = need_open(a.number)
    count = len(c.steps)
    if any(not 1 <= k <= count for k in a.step):
        raise Refused(f"#{c.number} has {count} steps")
    seen = iter(range(1, count + 1))
    body = STEP_RE.sub(lambda m: f"- [{'x' if next(seen) in a.step else m.group(1)}] {m.group(2)}", c.body)
    patch(c, {"body": body})
    print(f"#{c.number} {sum(1 for t, _ in STEP_RE.findall(body) if t == 'x')}/{count}")


def cmd_note(a):
    c = need_open(a.number)
    patch(c, {"body": with_block(c.body, note=a.text)})


def hand(state, yours):
    def run(a):
        c = need_open(a.number)
        change(c, state, yours=yours, body=with_first(with_block(c.body, work=""), a.text))
        print(f"#{c.number} {state or 'sinu kord'}: {c.title}")

    return run


def cmd_stop(a):
    c = need_open(a.number)
    change(c, None, yours=c.yours, body=with_block(with_wish(c.body), work=""))
    print(f"#{c.number} is back in the queue")


def cmd_done(a):
    c = need_open(a.number)
    left = [text for ticked, text in c.steps if ticked == " "]
    if left and not a.anyway and not a.dropped:
        raise Refused(f"#{c.number} has steps left: {'; '.join(left)}. Tick them, or say --anyway \"<why>\"")
    parts = [] if a.dropped else [p["number"] for p in api("GET", f"issues/{c.number}/sub_issues") or [] if p["state"] == "open"]
    if parts:
        raise Refused(f"#{c.number} has open parts: " + ", ".join(f"#{n}" for n in parts))
    body = with_block(c.body, work="")
    if a.anyway:
        body = with_block(body, note="\n\n".join(filter(None, [note_of(body), a.anyway])))
    change(c, None, body=body,
           more={"state": "closed", "state_reason": "not_planned" if a.dropped else "completed"})
    print(f"#{c.number} closed: {c.title}")


def group(c):
    if c.state == RUNNING:
        return "Töös"
    if c.state == REVIEW:
        return "Vaata üle"
    if c.state == PAUSED:
        return "Pausil"
    if c.blockers:
        return "Ootab teist tööd"
    if c.yours:
        return "Sinu kord"
    return "Agent saab ise" if AGENT in c.labels else "Järjekorras"


def cmd_list(_):
    groups = {}
    for c in open_cards():
        groups.setdefault(group(c), []).append(c)
    for name in ("Sinu kord", "Vaata üle", "Töös", "Agent saab ise", "Järjekorras", "Ootab teist tööd", "Pausil"):
        if name not in groups:
            continue
        print(f"{name} ({len(groups[name])})")
        for c in sorted(groups[name], key=lambda c: c.number):
            waits = f" (ootab {', '.join(f'#{b}' for b in c.blockers)})" if c.blockers else ""
            print(f"  #{c.number} {c.title}{waits} - {c.first}")


@functools.lru_cache(maxsize=None)
def main_checkout():
    """The checkout that holds repos/, also from a worktree of the root."""
    common = subprocess.run(
        ["git", "-C", str(ROOT), "rev-parse", "--path-format=absolute", "--git-common-dir"],
        capture_output=True, encoding="utf-8",
    ).stdout.strip()
    return Path(common).parent if common.endswith("/.git") else ROOT


@functools.lru_cache(maxsize=None)
def newest_commit(repo):
    """Unix time of the newest commit on any branch, or None when not cloned."""
    main = main_checkout()
    path = main if repo == "khe-workspace" else main / "repos" / repo
    if not (path / ".git").exists():
        return None
    out = subprocess.run(
        ["git", "--no-optional-locks", "-C", str(path), "for-each-ref", "--sort=-committerdate", "--count=1",
         "--format=%(committerdate:unix)", "refs/heads", "refs/remotes/origin"],
        capture_output=True, encoding="utf-8",
    ).stdout.strip()
    return int(out) if out.isdigit() else None


def quiet_hours(c, now):
    """Whole hours without a commit in its repos or a change on the card; 0 when unknown."""
    # Every session commits to khe-meta, so its commits show nothing.
    times = [newest_commit(r) for r in c.work[2] if r != "khe-meta"] if c.work else []
    if None in times:
        return 0
    return int((now - max([c.updated.timestamp(), *times])) // 3600)


def cmd_running(_):
    """One line per running card. It reaches every session, so nothing on it is
    free text: a repo not known here is counted, not named."""
    now, known = datetime.datetime.now().timestamp(), known_repos()
    for c in [c for c in running_cards() if c.work][:MAX_LINES]:
        machine, date, repos = c.work
        here = [r for r in repos if r in known]
        words = [f"#{c.number}{' plan' if c.plan else ''}: {machine} {date}", *here]
        if len(here) < len(repos):
            words.append(f"(and {len(repos) - len(here)} not in this checkout's repos.yaml)")
        hours = quiet_hours(c, now)
        print(" ".join(words) + (f" quiet {hours}h" if hours >= QUIET_HOURS else ""))


def plan_files():
    """Each plan's text on khe-meta's origin/main, by name."""
    meta = str(main_checkout() / "repos/khe-meta")
    names = subprocess.run(
        ["git", "-C", meta, "ls-tree", "--name-only", "origin/main", "plans/"], capture_output=True, encoding="utf-8"
    )
    if names.returncode:
        raise ApiError("khe-meta's origin/main could not be read")
    names = [n for n in names.stdout.split("\n") if n.endswith(".md")]
    # One cat-file for all of them: some hundred plans, one process.
    out = subprocess.run(
        ["git", "-C", meta, "cat-file", "--batch"],
        input="".join(f"origin/main:{n}\n" for n in names).encode(), capture_output=True,
    ).stdout
    plans, at = {}, 0
    for n in names:
        end = out.index(b"\n", at)
        size = int(out[at:end].split()[-1])
        plans[n[len("plans/"):-len(".md")]] = out[end + 1 : end + 1 + size].decode("utf-8", "replace")
        at = end + size + 2
    return plans


def closed(text):
    status = STATUS_RE.search(text)
    return bool(status) and status.group(1).lower() in ("done", "superseded", "dropped")


def problems(cards, plans, now):
    planned = {c.plan for c in cards}
    for c in cards:
        if c.state == RUNNING:
            if not c.work:
                yield f"#{c.number} is marked running, but by whom is not said"
            elif (hours := quiet_hours(c, now)) >= QUIET_HOURS:
                yield f"#{c.number} is marked running, with no commit for {hours} h"
        if c.state == REVIEW and now - c.updated.timestamp() > REVIEW_DAYS * 86400:
            yield f"#{c.number} has waited for a look for over {REVIEW_DAYS} days"
        if c.plan and c.plan not in plans:
            yield f"#{c.number} names a plan that is gone: {c.plan}"
        if c.plan in plans and closed(plans[c.plan]):
            yield f"#{c.number} is open, but its plan is closed: {c.plan}"
    for name, text in sorted(plans.items()):
        if closed(text):
            continue
        if name not in planned:
            yield f"open plan without a card: {name}"


def cmd_check(_):
    for line in problems(open_cards(), plan_files(), datetime.datetime.now().timestamp()):
        print(line)


def cmd_gate(_):
    """For the commit gate: the repos each running card runs in, its machine and its plan."""
    print(
        json.dumps(
            {
                str(c.number): {
                    "repos": c.work[2] if c.work else [],
                    "machine": c.work[0] if c.work else None,
                    "plan": c.plan,
                }
                for c in running_cards()
            }
        )
    )


def cmd_labels(_):
    have = {label["name"] for label in json.loads(gh(["label", "list", "--repo", REPO, "--limit", "200", "--json", "name"]))}
    want = dict(LABELS)
    want.update({f"repo:{r}": (REPO_COLOUR, "") for r in sorted(known_repos())})
    for name, (colour, text) in want.items():
        if name not in have:
            api("POST", "labels", {"name": name, "color": colour, "description": text})
            print(f"made {name}")


def parser():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="verb", required=True)

    def verb(name, run, *args):
        v = sub.add_parser(name)
        v.set_defaults(run=run)
        for flag, options in args:
            v.add_argument(flag, **options)

    number = ("number", {"type": lambda s: int(s.lstrip("#"))})
    text = ("text", {})
    many = {"action": "append", "default": []}
    verb("new", cmd_new, ("title", {}), ("--first", {"required": True}), ("--repo", many), ("--plan", {}),
         ("--parent", {"type": int}), ("--step", many), ("--text", {}), ("--blocked-by", {**many, "type": int}),
         ("--agent", {"action": "store_true"}), ("--yours", {"action": "store_true"}))
    verb("start", cmd_start, number, ("machine", {"choices": MACHINES}), ("repo", {"nargs": "+"}), ("--anyway", {}))
    verb("tick", cmd_tick, number, ("step", {"type": int, "nargs": "+"}))
    verb("note", cmd_note, number, text)
    verb("yours", hand(None, True), number, text)
    verb("review", hand(REVIEW, True), number, text)
    verb("pause", hand(PAUSED, False), number, text)
    verb("stop", cmd_stop, number)
    verb("done", cmd_done, number, ("--anyway", {}), ("--dropped", {"action": "store_true"}))
    for name, run in (("list", cmd_list), ("running", cmd_running), ("check", cmd_check), ("gate", cmd_gate), ("labels", cmd_labels)):
        verb(name, run)
    return p


def main(argv):
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    args = parser().parse_args(argv)
    try:
        args.run(args)
    except (Refused, Unreachable, NoLogin, ApiError) as e:
        print(f"cards: {e}", file=sys.stderr)
        return e.code
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
