#!/usr/bin/env python3
"""PreToolUse adapter for Antigravity's ask_question tool.

Translates Antigravity's payload (toolCall.args.questions with string options)
to Claude Code's AskUserQuestion schema and delegates to
.claude/hooks/question-language.py.
"""

import json
import subprocess
import sys
from pathlib import Path


def allow():
    print('{"decision":"allow"}')
    return 0


def main():
    for s in (sys.stdin, sys.stdout, sys.stderr):
        if hasattr(s, "reconfigure"):
            s.reconfigure(encoding="utf-8")
    try:
        questions = json.load(sys.stdin)["toolCall"]["args"]["questions"]
        if not isinstance(questions, list):
            return allow()
    except (ValueError, KeyError, TypeError):
        return allow()

    translated = [
        {
            "question": q.get("question") or "",
            "options": [
                {"description": o if isinstance(o, str) else (o.get("description") or o.get("label") or "")}
                for o in (q.get("options") or [])
                if isinstance(o, (str, dict))
            ],
        }
        for q in questions
        if isinstance(q, dict)
    ]
    hook = Path(__file__).resolve().parent.parent.parent / ".claude/hooks/question-language.py"
    if not hook.is_file():
        return allow()
    res = subprocess.run(
        [sys.executable, "-X", "utf8", str(hook)],
        input=json.dumps({"tool_input": {"questions": translated}}),
        capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    if res.returncode == 2:
        reason = (res.stderr or "Ask the operator in Estonian.").strip()
        print(json.dumps({"decision": "deny", "reason": reason}, ensure_ascii=False))
        return 0
    return allow()


if __name__ == "__main__":
    sys.exit(main())
