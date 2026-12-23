#!/usr/bin/env python3
"""PreToolUse guard: block destructive shell commands and contract tampering."""
from __future__ import annotations

import json
import re
import sys

USAGE = """Usage: pre_bash_guard.py [--help]

Reads a Claude Code PreToolUse hook JSON payload from stdin.
Exit 0 to allow the Bash command; exit 2 with [guard BLOCKED] and [remediation]
on stderr to block destructive commands or shell overwrites of feature_list.json.
"""

BLOCKED_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    (
        re.compile(
            r"\brm\s+-[a-zA-Z]*r[a-zA-Z]*f[a-zA-Z]*\b"
            r"|\brm\s+-[a-zA-Z]*f[a-zA-Z]*r[a-zA-Z]*\b"
            r"|\brm\s+.*(?:--recursive\b.*--force\b|--force\b.*--recursive\b)"
        ),
        "rm -rf is blocked. Preview with 'git clean -n' or remove a single explicit file.",
    ),
    (
        re.compile(r"\bgit\s+push\b.*(?:--force(?:-with-lease)?\b|-f\b)"),
        "Force-pushing remote branches is blocked. Confirm with a human before rewriting remote history.",
    ),
    (
        re.compile(r"\bgit\s+reset\b.*--hard\b"),
        "git reset --hard is blocked. Use 'git checkout -- <file>' to revert specific files safely.",
    ),
    (
        re.compile(r"\bgit\s+clean\b.*(?:-[a-zA-Z]*f[a-zA-Z]*\b|--force\b)"),
        "git clean -f is blocked because it permanently deletes untracked files. Preview with 'git clean -n' first.",
    ),
    (
        re.compile(r"\b(?:curl|wget)\b[^|;\n]*\|\s*(?:sudo\s+)?(?:ba|z|da)?sh\b"),
        "Piping remote scripts directly into a shell is blocked. Download and inspect the script before executing.",
    ),
    (
        re.compile(r"(?:>|tee\s+|sed\s+-i|truncate\b|\bmv\b|\bcp\b|\brm\b).*feature_list\.json"),
        "Modifying or deleting feature_list.json via shell is blocked. Use the Edit tool to flip only 'passes' after verification.",
    ),
]


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if any(arg in ("-h", "--help") for arg in args):
        print(USAGE.strip())
        return 0

    try:
        payload = json.load(sys.stdin)
    except json.JSONDecodeError as exc:
        print(f"[guard] Failed to parse hook JSON input: {exc}", file=sys.stderr)
        return 2

    if not isinstance(payload, dict):
        print("[guard] Hook JSON payload must be an object.", file=sys.stderr)
        return 2

    tool_input = payload.get("tool_input")
    cmd = str(tool_input.get("command", "")) if isinstance(tool_input, dict) else ""

    for pattern, remediation in BLOCKED_PATTERNS:
        if pattern.search(cmd):
            print(f"[guard BLOCKED] Command triggered safety rule: {cmd}", file=sys.stderr)
            print(f"[remediation] {remediation}", file=sys.stderr)
            return 2

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
