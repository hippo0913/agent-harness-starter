# agent-harness-starter

[![Tests](https://github.com/hippo0913/agent-harness-starter/actions/workflows/test.yml/badge.svg)](https://github.com/hippo0913/agent-harness-starter/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

面向 Coding Agent（Claude Code、OpenAI Codex CLI 等）的 Git 仓库最小护栏模板与安装脚本。零第三方依赖：仅使用纯 Bash、Python 3.10+ 标准库和 `jq`。

[English](README.md) · [简体中文](README.zh-CN.md) · [Agent Harness 工程化笔记系列](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/harness-engineering-series-index/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)

---

## 解决什么问题

往仓库根目录塞一份 500 行的提示词，拦不住 Coding Agent 执行破坏性命令，也挡不住它悄悄改松测试断言或未验先交。

本仓库将 [Agent Harness 工程化笔记系列](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/harness-engineering-series-index/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter) 中的四层最小闭环整理为可直接装入现有 Git 仓库的模板文件：

1. **精简规则索引**：50 行以内的 `AGENTS.md`、`CLAUDE.md` 薄包装，以及 6 层单向依赖说明 `ARCHITECTURE.md`。
2. **落盘状态与交接**：`feature_list.json` 结构化验收清单、`claude-progress.txt` 跨会话交接日志，以及幂等的 `init.sh` 基线冒烟脚本。
3. **OS 沙箱与确定性 Hooks**：`.claude/settings.json`（关闭无沙箱降级）、`PreToolUse` 高危命令拦截（`exit 2` + `stderr` 修复建议），以及带防死循环保护的 `Stop` 收尾校验。
4. **测试目录防篡改脚本**：`scripts/verify-test-integrity.sh`，通过外部 SHA-256 清单检测奖励作弊（Reward Hacking）。

```mermaid
flowchart LR
    R["1. 规则层: AGENTS.md + ARCHITECTURE.md"] --> S["2. 状态层: init.sh + feature_list.json"]
    S --> H["3. 沙箱与 Hooks: PreToolUse + Stop 门禁"]
    H --> E["4. 防作弊校验: 外部 SHA-256 测试锁"]
```

---

## 仓库目录结构

```text
agent-harness-starter/
├── bootstrap.sh                                  # 安全安装、自检、备份与回滚脚本
├── template/
│   ├── AGENTS.md                                 # 50 行以内的入口目录索引
│   ├── CLAUDE.md                                 # 薄包装（@AGENTS.md）
│   ├── ARCHITECTURE.md                           # 6 层单向依赖与 Providers 横切边界
│   ├── init.sh                                   # 幂等基线冒烟脚本
│   ├── feature_list.json                         # 结构化功能验收清单示例
│   ├── claude-progress.txt                       # 4 行固定格式的跨会话交接日志模板
│   ├── docs/
│   │   ├── design-docs/.gitkeep
│   │   └── exec-plans/.gitkeep
│   ├── .claude/
│   │   ├── settings.json                         # OS 沙箱、deny 规则与 PreToolUse / Stop Hooks
│   │   └── hooks/
│   │       ├── pre_bash_guard.py                 # 拦截 rm -rf、强推、hard reset 与 Shell 覆盖清单
│   │       └── stop_quality_gate.py              # 校验 feature_list.json Schema 与可选快速检查
│   ├── scripts/
│   │   └── verify-test-integrity.sh              # 测试目录 SHA-256 锁定与篡改检测脚本
│   ├── codex.config.toml.example                 # Codex CLI 沙箱与审批分离示例配置
│   └── .mcp.json.example                         # 最小权限 MCP 配置示例
└── tests/
    ├── test_hooks.py                             # Hooks 的 Python unittest 单测
    └── test_scripts.sh                           # 脚本与 bootstrap.sh 的 Bash 集成测试
```

---

## 环境前提

- Git 2.30+、Bash、Python 3.10+、`jq`
- 启用 Claude Code OS 沙箱（`sandbox.failIfUnavailable: true`）时：Linux / WSL2 需安装 `bubblewrap`（`bwrap`）与 `socat`，macOS 使用系统自带 `sandbox-exec`

---

## 快速上手

### 1. 克隆仓库并预演安装内容（不写任何文件）

```bash
git clone https://github.com/hippo0913/agent-harness-starter.git
cd agent-harness-starter
./bootstrap.sh --target /path/to/your-repo --dry-run
```

### 2. 安装到目标仓库

默认跳过目标仓库中已存在的文件，不会静默覆盖原有配置：

```bash
./bootstrap.sh --target /path/to/your-repo
```

按层按需安装（支持 `rules`、`state`、`hooks`、`eval-guard` 或逗号组合）：

```bash
./bootstrap.sh --target /path/to/your-repo --only rules,hooks
```

### 3. 运行 5 步自检

可对已安装的目标仓库执行，也可直接对 `template/` 目录自检：

```bash
./bootstrap.sh --verify --target /path/to/your-repo
# 或直接校验仓库内置模板：
./bootstrap.sh --verify --target ./template
```

`--verify` 依次验证 5 项：
1. 用 `jq` 校验 `feature_list.json` 结构与必填字段。
2. `pre_bash_guard.py` 拦截 `rm -rf build/` 并返回 `exit 2`，`stderr` 包含 `[guard BLOCKED]` 与 `[remediation]`。
3. `pre_bash_guard.py` 静默放行 `git status --short`（`exit 0`）。
4. `stop_quality_gate.py` 在 `{"stop_hook_active":false}` 下正常通过（`exit 0`）。
5. `bash ./init.sh` 基线检查通过，并提示本机 OS 沙箱二进制（`bwrap` + `socat` 或 `sandbox-exec`）是否就绪。

### 4. 覆盖安装与自动备份回滚

使用 `--force` 覆盖已有文件前，脚本会自动把原文件备份到 `<target>/.harness-backup/<timestamp>/`：

```bash
./bootstrap.sh --target /path/to/your-repo --force
# 需要回退时按输出路径一键还原：
./bootstrap.sh --target /path/to/your-repo --restore /path/to/your-repo/.harness-backup/<timestamp>
```

---

## 分层模块一览

| 层级（`--only`） | 包含文件 | 职责说明 |
| :--- | :--- | :--- |
| `rules` | `AGENTS.md`、`CLAUDE.md`、`ARCHITECTURE.md`、`docs/design-docs/`、`docs/exec-plans/` | 将根目录入口控制在 50 行以内，并写清 6 层单向依赖（`Types -> Config -> Repo -> Service -> Runtime -> UI` + `Providers`）。 |
| `state` | `init.sh`、`feature_list.json`、`claude-progress.txt` | 跨会话交接三件套：开工验基线、单会话只认领一条 `passes: false` 条目、收尾追加 4 行交接记录。 |
| `hooks` | `.claude/settings.json`、`.claude/hooks/pre_bash_guard.py`、`.claude/hooks/stop_quality_gate.py`、`codex.config.toml.example`、`.mcp.json.example` | 启用不可降级的 OS 沙箱，执行前拦截高危 Shell 命令并把修复建议打到 `stderr`，收尾前检查契约并通过 `stop_hook_active` 防止死循环。 |
| `eval-guard` | `scripts/verify-test-integrity.sh` | 启动 Agent 前将 `tests/` 目录的 SHA-256 清单锁到外部路径，运行后比对，发现任何增删改立即返回 `exit 2`。 |

### 在 CI 或宿主机包装脚本中使用测试防篡改校验

清单路径必须放在 Agent 沙箱不可写的外部目录（不要写死在共享 `/tmp` 中）：

```bash
export HARNESS_MANIFEST="/var/lib/harness-ci/${JOB_ID:-local}-tests.sha256"
./scripts/verify-test-integrity.sh tests lock
# 在隔离沙箱中运行 Coding Agent（如 claude -p / codex exec）
./scripts/verify-test-integrity.sh tests verify
```

`verify` 返回 `0` 表示测试目录未被修改，返回 `2` 表示检测到篡改。

### 自定义 `Stop` 快速检查命令

默认情况下，`stop_quality_gate.py` 会校验 `feature_list.json`，并在 `package.json` 定义了 `typecheck` 脚本时自动执行 `npm run --silent typecheck`。其他技术栈可通过环境变量 `HARNESS_STOP_CHECK_CMD` 挂接 10 秒内完成的快速静态检查；不要把耗时几分钟的全量测试塞进 `Stop` Hook。

关于 MCP 权限：`.mcp.json.example` 仅作最小配置参考。服务端声明的 `readOnlyHint` 只是提示信息，不能当作安全边界，硬限制必须依赖 OS 沙箱、`permissions.deny` 与 `PreToolUse` Hook。

---

## 哪些场景没必要上这套模板

- 一次性脚本或临时数据处理：配规则和沙箱的时间比写完脚本还长。
- 生产密钥、IAM 权限、生产库迁移或计费逻辑：不要靠提示词兜底，应物理剥离写权限，只让 Agent 出方案。
- 未隔离工作目录的并发多 Agent：先用 Git Worktree 分开工作树，否则保持串行。

---

## 运行测试

```bash
bash -n bootstrap.sh template/init.sh template/scripts/verify-test-integrity.sh tests/test_scripts.sh
python3 -m unittest discover -s tests -v
bash tests/test_scripts.sh
```

---

## 配套系列文章

本仓库所有配置与脚本均提取自 **[小河马的博客](https://hippo0913.com/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)**（支持 8 语种）上的 5 篇 Agent Harness 工程化笔记：

- **系列目录**：[Agent Harness 工程化笔记 · 目录](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/harness-engineering-series-index/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)
- **#1 搭建手册**：[Agent Harness 搭建手册：规则目录、沙箱与 Hooks 最小闭环](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/01-harness-architecture-and-setup-handbook/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)
- **#2 使用教程**：[Agent Harness 使用教程：从单会话交接到多 Agent 实战](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/02-harness-daily-workflow-and-usage-tutorial/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)
- **#3 优化指南**：[Agent Harness 优化指南：上下文预算、Evals 与反作弊](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/03-harness-optimization-and-evals-guide/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)
- **#4 避坑笔记**：[Agent Harness 避坑笔记：大厂复盘里最值钱的几条经验](https://hippo0913.com/2026/12/10/ai-tools/harness-engineering/04-harness-field-notes-pitfalls-and-lessons/?utm_source=github&utm_medium=readme_zh&utm_campaign=agent-harness-starter)
- [配套开源项目：`agy-multi-session-kit`](https://github.com/hippo0913/agy-multi-session-kit) — 面向 Google Antigravity（`agy` CLI）的零依赖多会话工程化套件
- [配套开源项目：`ubuntu-dev-workstation-kit`](https://github.com/hippo0913/ubuntu-dev-workstation-kit) — Ubuntu 22.04 / 24.04 GNOME 与经典 Vim 9 模块化配置套件（支持 `--dry-run` 与 `--restore`）

---

## 开源协议

[MIT](LICENSE) © 2026 hippo0913
