# agent-harness-starter

[![Tests](https://github.com/hippo0913/agent-harness-starter/actions/workflows/test.yml/badge.svg)](https://github.com/hippo0913/agent-harness-starter/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Drop-in starter files and guardrails for Git repositories used with coding agents (Claude Code, OpenAI Codex CLI, and similar tools). Zero third-party dependencies: pure Bash, Python 3.10+ standard library, and `jq`.

[English](README.md) · [简体中文](README.zh-CN.md) · [Engineering Notes Series](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/harness-engineering-series-index/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)

---

## Why Use This Template

Stuffing 500 lines of prose into a root prompt file does not stop a coding agent from running destructive shell commands, rewriting acceptance criteria, or claiming a task is done before checks pass.

This repository packages the minimal four-layer guardrail loop described in the [Agent Harness Engineering Notes](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/harness-engineering-series-index/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter) into files you can install into an existing Git repository in under a minute:

1. **Compact rules index** (`AGENTS.md` under 50 lines + `CLAUDE.md` wrapper + `ARCHITECTURE.md` 6-layer dependency spec).
2. **Disk-backed session state** (`feature_list.json`, `claude-progress.txt`, and an idempotent `init.sh` smoke script).
3. **OS sandbox & deterministic hooks** (`.claude/settings.json`, `PreToolUse` command guard with `exit 2` remediation feedback, and a `Stop` schema/lint gate with loop protection).
4. **Anti-reward-hacking test lock** (`scripts/verify-test-integrity.sh` using external SHA-256 manifests).

```mermaid
flowchart LR
    R["1. Rules: AGENTS.md + ARCHITECTURE.md"] --> S["2. State: init.sh + feature_list.json"]
    S --> H["3. Sandbox & Hooks: PreToolUse + Stop Gate"]
    H --> E["4. Eval Guard: External SHA-256 Test Lock"]
```

---

## Repository Structure

```text
agent-harness-starter/
├── bootstrap.sh                                  # Safe installer, verifier, and backup/restore tool
├── template/
│   ├── AGENTS.md                                 # <= 50-line entry index
│   ├── CLAUDE.md                                 # Thin wrapper (@AGENTS.md)
│   ├── ARCHITECTURE.md                           # 6-layer dependency direction + Providers boundary
│   ├── init.sh                                   # Idempotent baseline smoke check
│   ├── feature_list.json                         # Structured feature acceptance contract
│   ├── claude-progress.txt                       # 4-line cross-session handoff log
│   ├── docs/
│   │   ├── design-docs/.gitkeep
│   │   └── exec-plans/.gitkeep
│   ├── .claude/
│   │   ├── settings.json                         # OS sandbox, deny rules, PreToolUse & Stop hooks
│   │   └── hooks/
│   │       ├── pre_bash_guard.py                 # Blocks rm -rf, force push, hard reset, JSON clobber
│   │       └── stop_quality_gate.py              # Validates feature_list.json + optional fast check
│   ├── scripts/
│   │   └── verify-test-integrity.sh              # SHA-256 lock/verify guard against test tampering
│   ├── codex.config.toml.example                 # Codex CLI sandbox_mode & approval_policy example
│   └── .mcp.json.example                         # Minimal least-privilege MCP config example
└── tests/
    ├── test_hooks.py                             # Python unittest suite for hooks
    └── test_scripts.sh                           # Bash integration tests for scripts & bootstrap.sh
```

---

## Requirements

- Git 2.30+, Bash, Python 3.10+, and `jq`
- For Claude Code OS sandboxing (`sandbox.failIfUnavailable: true`): `bubblewrap` (`bwrap`) and `socat` on Linux/WSL2, or built-in `sandbox-exec` on macOS

---

## Quickstart

### 1. Clone & preview what will be installed (no files modified)

```bash
git clone https://github.com/hippo0913/agent-harness-starter.git
cd agent-harness-starter
./bootstrap.sh --target /path/to/your-repo --dry-run
```

### 2. Install into your repository

Existing files are skipped by default so your current setup is never clobbered:

```bash
./bootstrap.sh --target /path/to/your-repo
```

Install only specific layers (`rules`, `state`, `hooks`, `eval-guard`, or comma-separated combinations):

```bash
./bootstrap.sh --target /path/to/your-repo --only rules,hooks
```

### 3. Run the 5-step self-check

You can run `--verify` against an installed repository—or directly against `template/` before installing:

```bash
./bootstrap.sh --verify --target /path/to/your-repo
# Or verify the template directory directly:
./bootstrap.sh --verify --target ./template
```

`--verify` checks:
1. `feature_list.json` schema and required keys via `jq`.
2. `pre_bash_guard.py` blocks `rm -rf build/` with `exit 2`, `[guard BLOCKED]`, and `[remediation]`.
3. `pre_bash_guard.py` allows `git status --short` with `exit 0`.
4. `stop_quality_gate.py` passes with `{"stop_hook_active":false}`.
5. `bash ./init.sh` succeeds and reports OS sandbox binary availability (`bwrap` + `socat` or `sandbox-exec`).

### 4. Overwrite with automatic backup & restore

If you pass `--force`, every overwritten file is backed up first under `<target>/.harness-backup/<timestamp>/`:

```bash
./bootstrap.sh --target /path/to/your-repo --force
# Roll back from the printed backup directory:
./bootstrap.sh --target /path/to/your-repo --restore /path/to/your-repo/.harness-backup/<timestamp>
```

---

## Modules & Layers

| Layer (`--only`) | Files | Purpose |
| :--- | :--- | :--- |
| `rules` | `AGENTS.md`, `CLAUDE.md`, `ARCHITECTURE.md`, `docs/design-docs/`, `docs/exec-plans/` | Keeps the root prompt compact (`< 50` lines) and defines one-way layer imports (`Types -> Config -> Repo -> Service -> Runtime -> UI` + `Providers`). |
| `state` | `init.sh`, `feature_list.json`, `claude-progress.txt` | Supports cross-session handoffs: verify baseline health, claim one `passes: false` item, and log a 4-line handoff entry. |
| `hooks` | `.claude/settings.json`, `.claude/hooks/pre_bash_guard.py`, `.claude/hooks/stop_quality_gate.py`, `codex.config.toml.example`, `.mcp.json.example` | Enables fail-closed OS sandboxing, blocks high-risk Bash calls with actionable remediation on `stderr`, and guards session exit with `stop_hook_active` loop protection. |
| `eval-guard` | `scripts/verify-test-integrity.sh` | Locks SHA-256 hashes of `tests/` into an external path before an agent run and exits `2` if tests were modified, added, or deleted. |

### Using the Test Integrity Guard in CI or Wrapper Scripts

Store the manifest outside the directory writable by the agent sandbox:

```bash
export HARNESS_MANIFEST="/var/lib/harness-ci/${JOB_ID:-local}-tests.sha256"
./scripts/verify-test-integrity.sh tests lock
# Run your coding agent in its sandbox here
./scripts/verify-test-integrity.sh tests verify
```

`verify` exits `0` if `tests/` is untouched and `2` if any file changed.

### Optional Stop-Gate Command

By default, `stop_quality_gate.py` validates `feature_list.json` and runs `npm run --silent typecheck` if `package.json` defines a `typecheck` script. For other stacks, set `HARNESS_STOP_CHECK_CMD` to a fast (< 10s) check—do not put multi-minute full test suites inside a `Stop` hook.

Note on MCP permissions: `.mcp.json.example` mounts only what the workflow needs. Remember that `readOnlyHint` declared by an MCP server is advisory only, not a security boundary; enforce hard limits through OS sandboxing, `permissions.deny`, and `PreToolUse` hooks.

---

## When Not to Use This

Skip heavy harness scaffolding for:
- One-off data scripts or throwaway prototypes where setup takes longer than the task.
- Production credentials, IAM changes, database migrations, or billing logic (strip write access physically instead of relying on prompt rules).
- Parallel agents sharing one working directory (use separate Git worktrees first).

---

## Running Tests

```bash
bash -n bootstrap.sh template/init.sh template/scripts/verify-test-integrity.sh tests/test_scripts.sh
python3 -m unittest discover -s tests -v
bash tests/test_scripts.sh
```

---

## Companion Blog Series

This starter repository is extracted directly from the 5-post Agent Harness engineering series on **[Hippo's Tech Blog](https://hippo0913.com/en/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)** (available in 8 languages):

- **Series Index**: [Agent Harness Engineering Notes: Series Index](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/harness-engineering-series-index/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)
- **#1 Setup**: [Agent Harness Setup: Rules, Sandboxes, and Hooks](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/01-harness-architecture-and-setup-handbook/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)
- **#2 Workflow**: [Agent Harness Workflows: Handoffs to Multi-Agent](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/02-harness-daily-workflow-and-usage-tutorial/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)
- **#3 Tuning & Evals**: [Agent Harness Tuning: Context, Evals & Anti-Cheating](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/03-harness-optimization-and-evals-guide/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)
- **#4 Field Lessons**: [Agent Harness Pitfalls: Field Lessons & Trade-Offs](https://hippo0913.com/en/2026/12/10/ai-tools/harness-engineering/04-harness-field-notes-pitfalls-and-lessons/?utm_source=github&utm_medium=readme&utm_campaign=agent-harness-starter)
- [Also check out `agy-multi-session-kit`](https://github.com/hippo0913/agy-multi-session-kit) — Zero-dependency multi-session guardrail toolkit for Google Antigravity (`agy` CLI)
- [Also check out `ubuntu-dev-workstation-kit`](https://github.com/hippo0913/ubuntu-dev-workstation-kit) — Modular Ubuntu 22.04 / 24.04 GNOME & classic Vim 9 config kit with `--dry-run` and `--restore`

---

## License

[MIT](LICENSE) © 2026 hippo0913
