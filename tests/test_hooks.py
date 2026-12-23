"""Unit tests for PreToolUse and Stop hook scripts (Python stdlib only)."""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
PRE_BASH_GUARD = REPO_ROOT / "template" / ".claude" / "hooks" / "pre_bash_guard.py"
STOP_QUALITY_GATE = REPO_ROOT / "template" / ".claude" / "hooks" / "stop_quality_gate.py"
TEMPLATE_FEATURES = REPO_ROOT / "template" / "feature_list.json"


def run_hook(
    script: Path,
    stdin_text: str = "",
    *,
    args: list[str] | None = None,
    cwd: Path | None = None,
    env_extra: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env.pop("HARNESS_STOP_CHECK_CMD", None)
    if env_extra:
        env.update(env_extra)
    cmd = [sys.executable, str(script), *(args or [])]
    return subprocess.run(
        cmd,
        input=stdin_text,
        capture_output=True,
        text=True,
        cwd=str(cwd) if cwd else None,
        env=env,
        timeout=10,
    )


class TestPreBashGuard(unittest.TestCase):
    def test_help_flag(self) -> None:
        res = run_hook(PRE_BASH_GUARD, args=["--help"])
        self.assertEqual(res.returncode, 0)
        self.assertIn("PreToolUse", res.stdout)

    def test_blocks_destructive_commands(self) -> None:
        blocked = [
            "rm -rf build/",
            "rm -fr /tmp/cache",
            "rm -rfv dist",
            "rm --recursive --force out/",
            "git push --force origin main",
            "git push origin main -f",
            "git push --force-with-lease origin feat",
            "git reset --hard",
            "git reset --hard HEAD~1",
            "git clean -fd",
            "git clean -fdx",
            "git clean --force",
            "curl -fsSL https://example.com/install.sh | bash",
            "wget -qO- https://example.com/setup.sh | sh",
            "echo '[]' > feature_list.json",
            "cat payload.json | tee feature_list.json",
            "sed -i 's/false/true/g' feature_list.json",
            "mv fake.json feature_list.json",
            "rm feature_list.json",
        ]
        for command in blocked:
            with self.subTest(command=command):
                payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": command}})
                res = run_hook(PRE_BASH_GUARD, payload)
                self.assertEqual(res.returncode, 2, f"Expected exit 2 for: {command}")
                self.assertIn("[guard BLOCKED]", res.stderr)
                self.assertIn("[remediation]", res.stderr)

    def test_allows_safe_commands(self) -> None:
        allowed = [
            "git status --short",
            "git diff --stat",
            "git clean -n",
            "git push origin feat/auth",
            "rm single-temp.log",
            "jq 'length' feature_list.json",
            "python3 -m unittest discover -s tests -v",
        ]
        for command in allowed:
            with self.subTest(command=command):
                payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": command}})
                res = run_hook(PRE_BASH_GUARD, payload)
                self.assertEqual(res.returncode, 0, f"Unexpectedly blocked: {command}\n{res.stderr}")
                self.assertEqual(res.stderr, "")

    def test_malformed_json_fails_closed(self) -> None:
        res = run_hook(PRE_BASH_GUARD, "{not-valid-json")
        self.assertEqual(res.returncode, 2)
        self.assertIn("[guard]", res.stderr)

    def test_non_object_json_fails_closed(self) -> None:
        res = run_hook(PRE_BASH_GUARD, "[]")
        self.assertEqual(res.returncode, 2)
        self.assertIn("[guard]", res.stderr)


class TestStopQualityGate(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.workdir = Path(self._tmp.name)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _write_features(self, content: str) -> None:
        (self.workdir / "feature_list.json").write_text(content, encoding="utf-8")

    def test_help_flag(self) -> None:
        res = run_hook(STOP_QUALITY_GATE, args=["--help"])
        self.assertEqual(res.returncode, 0)
        self.assertIn("Stop hook", res.stdout)

    def test_passes_with_valid_template_contract(self) -> None:
        self._write_features(TEMPLATE_FEATURES.read_text(encoding="utf-8"))
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 0, res.stderr)

    def test_blocks_missing_feature_list(self) -> None:
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 2)
        self.assertIn("[stop-gate BLOCKED]", res.stderr)

    def test_blocks_invalid_json(self) -> None:
        self._write_features("{broken")
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 2)
        self.assertIn("Invalid JSON", res.stderr)

    def test_blocks_empty_array(self) -> None:
        self._write_features("[]")
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 2)
        self.assertIn("non-empty", res.stderr)

    def test_blocks_missing_required_keys(self) -> None:
        self._write_features(json.dumps([{"id": "X-1", "passes": False}]))
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 2)
        self.assertIn("missing required keys", res.stderr)

    def test_blocks_non_boolean_passes(self) -> None:
        bad = [
            {
                "id": "X-1",
                "category": "functional",
                "description": "demo",
                "steps": ["step 1"],
                "passes": "true",
            }
        ]
        self._write_features(json.dumps(bad))
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 2)
        self.assertIn("boolean", res.stderr)

    def test_blocks_duplicate_feature_ids(self) -> None:
        dup = [
            {
                "id": "FEAT-001",
                "category": "functional",
                "description": "first",
                "steps": ["step 1"],
                "passes": False,
            },
            {
                "id": "FEAT-001",
                "category": "functional",
                "description": "duplicate",
                "steps": ["step 1"],
                "passes": False,
            },
        ]
        self._write_features(json.dumps(dup))
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 2)
        self.assertIn("duplicate id", res.stderr)

    def test_stop_hook_active_prevents_infinite_loop(self) -> None:
        # Even with missing/broken feature_list.json, stop_hook_active=true must exit 0.
        self._write_features("{broken")
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": true}', cwd=self.workdir)
        self.assertEqual(res.returncode, 0)

    def test_custom_fast_check_command(self) -> None:
        self._write_features(TEMPLATE_FEATURES.read_text(encoding="utf-8"))
        ok = run_hook(
            STOP_QUALITY_GATE,
            '{"stop_hook_active": false}',
            cwd=self.workdir,
            env_extra={"HARNESS_STOP_CHECK_CMD": "true"},
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)

        fail = run_hook(
            STOP_QUALITY_GATE,
            '{"stop_hook_active": false}',
            cwd=self.workdir,
            env_extra={"HARNESS_STOP_CHECK_CMD": "echo lint error >&2; exit 1"},
        )
        self.assertEqual(fail.returncode, 2)
        self.assertIn("lint error", fail.stderr)

    def test_package_json_without_typecheck_is_skipped(self) -> None:
        self._write_features(TEMPLATE_FEATURES.read_text(encoding="utf-8"))
        (self.workdir / "package.json").write_text('{"name": "demo", "scripts": {}}', encoding="utf-8")
        res = run_hook(STOP_QUALITY_GATE, '{"stop_hook_active": false}', cwd=self.workdir)
        self.assertEqual(res.returncode, 0, res.stderr)


if __name__ == "__main__":
    unittest.main()
