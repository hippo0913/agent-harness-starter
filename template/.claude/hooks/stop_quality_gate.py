#!/usr/bin/env python3
"""Stop hook quality gate: validate feature_list.json schema and run fast check."""
from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

USAGE = """Usage: stop_quality_gate.py [--help]

Reads a Claude Code Stop hook JSON payload from stdin.
Exits 0 immediately when stop_hook_active is true to prevent infinite loops.
Otherwise validates feature_list.json and runs an optional fast check
(HARNESS_STOP_CHECK_CMD, or 'npm run --silent typecheck' if defined in package.json).
"""

REQUIRED_KEYS = {"id", "category", "description", "steps", "passes"}


def check_feature_contract(path: Path) -> str | None:
    if not path.exists():
        return "Missing feature_list.json. Confirm workspace files are intact."
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        return f"Invalid JSON in feature_list.json: {exc}"

    if not isinstance(data, list) or not data:
        return "feature_list.json must be a non-empty JSON array."

    seen_ids: set[str] = set()
    for idx, item in enumerate(data):
        if not isinstance(item, dict) or not REQUIRED_KEYS.issubset(item):
            return f"feature_list.json item #{idx} is missing required keys: {sorted(REQUIRED_KEYS)}"
        for key in ("id", "category", "description"):
            val = item.get(key)
            if not isinstance(val, str) or not val.strip():
                return f"feature_list.json item #{idx} '{key}' must be a non-empty string."
        item_id = item["id"].strip()
        if item_id in seen_ids:
            return f"feature_list.json has duplicate id '{item_id}' at item #{idx}."
        seen_ids.add(item_id)
        steps = item.get("steps")
        if not isinstance(steps, list) or not steps or not all(isinstance(s, str) and s.strip() for s in steps):
            return f"feature_list.json item #{idx} 'steps' must be a non-empty list of strings."
        if not isinstance(item.get("passes"), bool):
            return f"feature_list.json item #{idx} 'passes' must be a boolean."

    return None


def _has_npm_typecheck(package_json: Path) -> bool:
    if not package_json.exists():
        return False
    try:
        pkg = json.loads(package_json.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return False
    scripts = pkg.get("scripts") if isinstance(pkg, dict) else None
    return isinstance(scripts, dict) and isinstance(scripts.get("typecheck"), str)


def run_fast_check() -> str | None:
    custom_cmd = os.environ.get("HARNESS_STOP_CHECK_CMD", "").strip()
    if custom_cmd:
        try:
            res = subprocess.run(
                custom_cmd,
                shell=True,
                capture_output=True,
                text=True,
                timeout=15,
            )
        except subprocess.TimeoutExpired:
            return f"Fast check timed out (>15s): {custom_cmd}"
        if res.returncode != 0:
            msg = (res.stderr or res.stdout).strip()[-600:]
            return f"Fast check failed ({custom_cmd}):\n{msg}"
        return None

    if _has_npm_typecheck(Path("package.json")):
        try:
            res = subprocess.run(
                ["npm", "run", "--silent", "typecheck"],
                capture_output=True,
                text=True,
                timeout=15,
            )
        except subprocess.TimeoutExpired:
            return "npm run typecheck timed out (>15s)."
        except FileNotFoundError:
            return "package.json defines typecheck, but npm was not found on PATH."
        if res.returncode != 0:
            msg = (res.stderr or res.stdout).strip()[-600:]
            return f"typecheck failed:\n{msg}"

    return None


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if any(arg in ("-h", "--help") for arg in args):
        print(USAGE.strip())
        return 0

    raw = sys.stdin.read().strip()
    try:
        payload = json.loads(raw) if raw else {}
    except json.JSONDecodeError:
        payload = {}

    # Prevent infinite stop-hook retry loops
    if isinstance(payload, dict) and payload.get("stop_hook_active"):
        return 0

    err = check_feature_contract(Path("feature_list.json"))
    if err:
        print(f"[stop-gate BLOCKED] {err}", file=sys.stderr)
        return 2

    check_err = run_fast_check()
    if check_err:
        print(f"[stop-gate BLOCKED] {check_err}", file=sys.stderr)
        return 2

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
