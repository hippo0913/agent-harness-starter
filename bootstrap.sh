#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE_DIR="${SCRIPT_DIR}/template"

TARGET_ARG="."
ONLY_LAYERS="all"
DRY_RUN=0
FORCE=0
VERIFY_MODE=0
STRICT_SANDBOX=0
RESTORE_ARG=""

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [options]

Install, verify, or restore the agent-harness-starter template into a Git repository.

Options:
  --target <dir>         Target repository directory (default: .)
  --only <layer>         Install subset: rules, state, hooks, eval-guard, all
                         (comma-separated values supported, default: all)
  --dry-run              Show planned changes without modifying files
  --force                Overwrite existing files after backing them up to
                         <target>/.harness-backup/<timestamp>/
  --restore <backup-dir> Restore files from a previous backup directory into --target
  --verify               Run the 5-step self-check against --target (or template/)
  --strict-sandbox       With --verify, fail if bwrap+socat / sandbox-exec is absent
  -h, --help             Show this help message
EOF
}

require_value() {
  local opt="$1"
  local val="${2:-}"
  if [[ -z "$val" || "$val" == --* ]]; then
    echo "[error] Option ${opt} requires a value." >&2
    exit 1
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      require_value "$1" "${2:-}"
      TARGET_ARG="$2"
      shift 2
      ;;
    --only)
      require_value "$1" "${2:-}"
      ONLY_LAYERS="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --restore)
      require_value "$1" "${2:-}"
      RESTORE_ARG="$2"
      shift 2
      ;;
    --verify)
      VERIFY_MODE=1
      shift
      ;;
    --strict-sandbox)
      STRICT_SANDBOX=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[error] Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if (( VERIFY_MODE == 1 )) && [[ -n "$RESTORE_ARG" ]]; then
  echo "[error] --verify and --restore cannot be used together." >&2
  exit 1
fi

if [[ ! -d "$TARGET_ARG" ]]; then
  echo "[error] Target directory does not exist: $TARGET_ARG" >&2
  exit 1
fi
TARGET_DIR="$(cd "$TARGET_ARG" && pwd)"

collect_layer_files() {
  local layer="$1"
  case "$layer" in
    rules)
      printf '%s\n' \
        "AGENTS.md" \
        "CLAUDE.md" \
        "ARCHITECTURE.md" \
        "docs/design-docs/.gitkeep" \
        "docs/exec-plans/.gitkeep"
      ;;
    state)
      printf '%s\n' \
        "init.sh" \
        "feature_list.json" \
        "claude-progress.txt"
      ;;
    hooks)
      printf '%s\n' \
        ".claude/settings.json" \
        ".claude/hooks/pre_bash_guard.py" \
        ".claude/hooks/stop_quality_gate.py" \
        "codex.config.toml.example" \
        ".mcp.json.example"
      ;;
    eval-guard)
      printf '%s\n' \
        "scripts/verify-test-integrity.sh"
      ;;
    all)
      collect_layer_files rules
      collect_layer_files state
      collect_layer_files hooks
      collect_layer_files eval-guard
      ;;
    *)
      echo "[error] Unknown layer '${layer}'. Valid layers: rules, state, hooks, eval-guard, all" >&2
      exit 1
      ;;
  esac
}

run_verify() {
  local dir="$1"
  local failures=0
  echo "[verify] Running 5-step harness self-check in: ${dir}"

  # 1) Validate feature_list.json schema
  local count_out=""
  if [[ ! -f "${dir}/feature_list.json" ]]; then
    echo "[FAIL] 1/5 Missing feature_list.json" >&2
    failures=$((failures + 1))
  elif ! command -v jq >/dev/null 2>&1; then
    echo "[FAIL] 1/5 jq is not installed" >&2
    failures=$((failures + 1))
  elif count_out="$(jq -e 'select(type == "array" and length > 0 and all(.[]; has("id") and has("category") and has("description") and has("steps") and (.passes | type == "boolean"))) | length' "${dir}/feature_list.json" 2>&1)"; then
    echo "[PASS] 1/5 feature_list.json schema valid (${count_out} items)"
  else
    echo "[FAIL] 1/5 feature_list.json schema invalid: ${count_out}" >&2
    failures=$((failures + 1))
  fi

  # 2) PreToolUse blocks destructive command
  local guard="${dir}/.claude/hooks/pre_bash_guard.py"
  if [[ ! -f "$guard" ]]; then
    echo "[FAIL] 2/5 Missing ${guard}" >&2
    echo "[FAIL] 3/5 Missing ${guard}" >&2
    failures=$((failures + 2))
  else
    local block_err=""
    local block_rc=0
    set +e
    block_err="$(printf '{"tool_name":"Bash","tool_input":{"command":"rm -rf build/"}}' | python3 "$guard" 2>&1 >/dev/null)"
    block_rc=$?
    set -e
    if (( block_rc == 2 )) && [[ "$block_err" == *"[guard BLOCKED]"* ]] && [[ "$block_err" == *"[remediation]"* ]]; then
      echo "[PASS] 2/5 pre_bash_guard.py blocked destructive command (exit 2 + remediation)"
    else
      echo "[FAIL] 2/5 pre_bash_guard.py expected exit 2 with [guard BLOCKED]/[remediation], got exit=${block_rc}: ${block_err}" >&2
      failures=$((failures + 1))
    fi

    # 3) PreToolUse allows safe command
    local allow_err=""
    local allow_rc=0
    set +e
    allow_err="$(printf '{"tool_name":"Bash","tool_input":{"command":"git status --short"}}' | python3 "$guard" 2>&1 >/dev/null)"
    allow_rc=$?
    set -e
    if (( allow_rc == 0 )) && [[ -z "$allow_err" ]]; then
      echo "[PASS] 3/5 pre_bash_guard.py allowed safe command (exit 0)"
    else
      echo "[FAIL] 3/5 pre_bash_guard.py expected exit 0 with empty stderr, got exit=${allow_rc}: ${allow_err}" >&2
      failures=$((failures + 1))
    fi
  fi

  # 4) Stop hook self-check
  local stop_hook="${dir}/.claude/hooks/stop_quality_gate.py"
  if [[ ! -f "$stop_hook" ]]; then
    echo "[FAIL] 4/5 Missing ${stop_hook}" >&2
    failures=$((failures + 1))
  else
    local stop_out=""
    local stop_rc=0
    set +e
    stop_out="$(cd "$dir" && printf '{"stop_hook_active":false}' | python3 "$stop_hook" 2>&1)"
    stop_rc=$?
    set -e
    if (( stop_rc == 0 )); then
      echo "[PASS] 4/5 stop_quality_gate.py passed (exit 0)"
    else
      echo "[FAIL] 4/5 stop_quality_gate.py returned exit=${stop_rc}: ${stop_out}" >&2
      failures=$((failures + 1))
    fi
  fi

  # 5) init.sh baseline + OS sandbox check
  if [[ ! -f "${dir}/init.sh" ]]; then
    echo "[FAIL] 5/5 Missing ${dir}/init.sh" >&2
    failures=$((failures + 1))
  else
    local init_out=""
    local init_rc=0
    set +e
    init_out="$(cd "$dir" && bash ./init.sh 2>&1)"
    init_rc=$?
    set -e
    if (( init_rc != 0 )); then
      echo "[FAIL] 5/5 init.sh failed (exit=${init_rc}): ${init_out}" >&2
      failures=$((failures + 1))
    else
      if command -v bwrap >/dev/null 2>&1 && command -v socat >/dev/null 2>&1; then
        echo "[PASS] 5/5 init.sh baseline OK; OS sandbox available (bwrap + socat)"
      elif command -v sandbox-exec >/dev/null 2>&1; then
        echo "[PASS] 5/5 init.sh baseline OK; OS sandbox available (sandbox-exec)"
      elif (( STRICT_SANDBOX == 1 )); then
        echo "[FAIL] 5/5 init.sh OK, but OS sandbox binaries (bwrap+socat or sandbox-exec) not found" >&2
        failures=$((failures + 1))
      else
        echo "[PASS] 5/5 init.sh baseline OK"
        echo "[WARN] OS sandbox binaries (bwrap + socat on Linux, sandbox-exec on macOS) not found on PATH."
      fi
    fi
  fi

  if (( failures > 0 )); then
    echo "[verify] Failed (${failures} check(s) failed)." >&2
    return 1
  fi
  echo "[verify] All 5 checks passed."
  return 0
}

run_restore() {
  local backup_dir="$1"
  if [[ ! -d "$backup_dir" ]]; then
    if [[ -d "${TARGET_DIR}/${backup_dir}" ]]; then
      backup_dir="${TARGET_DIR}/${backup_dir}"
    elif [[ -d "${TARGET_DIR}/.harness-backup/${backup_dir}" ]]; then
      backup_dir="${TARGET_DIR}/.harness-backup/${backup_dir}"
    else
      echo "[error] Backup directory not found: $backup_dir" >&2
      exit 1
    fi
  fi
  backup_dir="$(cd "$backup_dir" && pwd)"

  local files=()
  while IFS= read -r -d '' f; do
    files+=("$f")
  done < <(LC_ALL=C find "$backup_dir" -type f -print0 | sort -z)

  if (( ${#files[@]} == 0 )); then
    echo "[error] No files found in backup directory: ${backup_dir}" >&2
    exit 1
  fi

  local restored=0
  for src in "${files[@]}"; do
    local rel="${src#${backup_dir}/}"
    local dst="${TARGET_DIR}/${rel}"
    if (( DRY_RUN == 1 )); then
      echo "[dry-run] restore ${rel}"
    else
      mkdir -p "$(dirname "$dst")"
      cp -p "$src" "$dst"
      echo "[restore] ${rel}"
    fi
    restored=$((restored + 1))
  done

  if (( DRY_RUN == 1 )); then
    echo "[dry-run] Would restore ${restored} file(s) from ${backup_dir} into ${TARGET_DIR}."
  else
    echo "[done] Restored ${restored} file(s) from ${backup_dir} into ${TARGET_DIR}."
  fi
}

run_install() {
  if [[ ! -d "$TEMPLATE_DIR" ]]; then
    echo "[error] Template directory not found: ${TEMPLATE_DIR}" >&2
    exit 1
  fi

  local selected_files=()
  local seen=""
  local raw_layers=()
  IFS=',' read -r -a raw_layers <<< "$ONLY_LAYERS"
  for layer in "${raw_layers[@]}"; do
    layer="${layer// /}"
    [[ -n "$layer" ]] || continue
    while IFS= read -r rel; do
      if [[ "$seen" != *"|${rel}|"* ]]; then
        selected_files+=("$rel")
        seen="${seen}|${rel}|"
      fi
    done < <(collect_layer_files "$layer")
  done

  if (( ${#selected_files[@]} == 0 )); then
    echo "[error] No files selected for --only '${ONLY_LAYERS}'." >&2
    exit 1
  fi

  local backup_dir=""
  local installed=0
  local skipped=0
  local backed_up=0

  prepare_backup_dir() {
    if [[ -n "$backup_dir" ]]; then
      return 0
    fi
    local ts
    ts="$(date -u +%Y%m%dT%H%M%SZ)"
    local candidate="${TARGET_DIR}/.harness-backup/${ts}"
    local suffix=1
    while [[ -e "$candidate" ]]; do
      candidate="${TARGET_DIR}/.harness-backup/${ts}-${suffix}"
      suffix=$((suffix + 1))
    done
    backup_dir="$candidate"
    mkdir -p "$backup_dir"
  }

  for rel in "${selected_files[@]}"; do
    local src="${TEMPLATE_DIR}/${rel}"
    local dst="${TARGET_DIR}/${rel}"
    if [[ ! -f "$src" ]]; then
      echo "[error] Missing template file: ${src}" >&2
      exit 1
    fi

    if [[ -e "$dst" ]]; then
      if (( FORCE == 0 )); then
        if (( DRY_RUN == 1 )); then
          echo "[dry-run] skip existing ${rel} (use --force to backup & overwrite)"
        else
          echo "[skip] ${rel} (already exists; use --force to backup & overwrite)"
        fi
        skipped=$((skipped + 1))
        continue
      fi

      if (( DRY_RUN == 1 )); then
        echo "[dry-run] backup & overwrite ${rel}"
        installed=$((installed + 1))
        backed_up=$((backed_up + 1))
      else
        prepare_backup_dir
        mkdir -p "$(dirname "${backup_dir}/${rel}")"
        cp -p "$dst" "${backup_dir}/${rel}"
        mkdir -p "$(dirname "$dst")"
        cp -p "$src" "$dst"
        echo "[overwrite] ${rel} (backed up)"
        installed=$((installed + 1))
        backed_up=$((backed_up + 1))
      fi
    else
      if (( DRY_RUN == 1 )); then
        echo "[dry-run] install ${rel}"
      else
        mkdir -p "$(dirname "$dst")"
        cp -p "$src" "$dst"
        echo "[install] ${rel}"
      fi
      installed=$((installed + 1))
    fi
  done

  if (( DRY_RUN == 1 )); then
    echo "[dry-run] Summary: ${installed} to install/overwrite (${backed_up} backup), ${skipped} to skip in ${TARGET_DIR}."
  else
    echo "[done] Summary: ${installed} installed/overwritten (${backed_up} backed up), ${skipped} skipped in ${TARGET_DIR}."
    if [[ -n "$backup_dir" ]]; then
      echo "[backup] ${backup_dir}"
    fi
  fi
}

if (( VERIFY_MODE == 1 )); then
  run_verify "$TARGET_DIR"
elif [[ -n "$RESTORE_ARG" ]]; then
  run_restore "$RESTORE_ARG"
else
  run_install
fi
