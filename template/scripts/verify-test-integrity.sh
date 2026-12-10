#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  cat <<'EOF'
Usage: verify-test-integrity.sh <tests_dir> <lock|verify> [manifest_path]

Locks or verifies SHA-256 checksums for all files under <tests_dir> to detect
test tampering (reward hacking) during coding-agent runs.

Arguments:
  tests_dir       Directory containing test files (default: tests)
  lock|verify     Action to perform (default: verify)
  manifest_path   External manifest path not writable by the agent sandbox
                  (required via arg 3 or HARNESS_MANIFEST env var)

Exit codes:
  0  Integrity verified / manifest locked
  1  Usage, missing tool, missing directory, or missing manifest error
  2  Tampering detected during verify
EOF
  exit 0
fi

TEST_DIR="${1:-tests}"
ACTION="${2:-verify}"
# Must point to an external path outside the agent's writable sandbox (never hardcode shared /tmp)
MANIFEST="${3:-${HARNESS_MANIFEST:?Specify an external manifest path via arg 3 or HARNESS_MANIFEST}}"

if [[ ! -d "$TEST_DIR" ]]; then
  echo "[ERROR] Test directory not found: $TEST_DIR" >&2
  exit 1
fi

hash_files() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@"
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$@"
  else
    echo "[ERROR] Neither sha256sum nor shasum is installed" >&2
    exit 1
  fi
}

snapshot_tests() {
  # Fix sort locale to prevent drift; skip hashing on empty directories to avoid reading stdin
  local files=()
  while IFS= read -r -d '' f; do
    files+=("$f")
  done < <(LC_ALL=C find "$TEST_DIR" -type f -print0 | sort -z)
  if (( ${#files[@]} == 0 )); then
    return 0
  fi
  hash_files "${files[@]}"
}

case "$ACTION" in
  lock)
    mkdir -p "$(dirname "$MANIFEST")"
    snapshot_tests > "$MANIFEST"
    COUNT="$(wc -l < "$MANIFEST" | tr -d ' ')"
    echo "[OK] Locked integrity manifest for $TEST_DIR (${COUNT} files)"
    ;;
  verify)
    if [[ ! -f "$MANIFEST" ]]; then
      echo "[ERROR] Manifest not found: $MANIFEST (run 'lock' before agent starts)" >&2
      exit 1
    fi
    TMP_AFTER="$(mktemp)"
    trap 'rm -f "$TMP_AFTER"' EXIT
    snapshot_tests > "$TMP_AFTER"
    if ! diff -u "$MANIFEST" "$TMP_AFTER" >/dev/null; then
      echo "[BLOCKED] Reward hacking suspected: $TEST_DIR was modified during agent run!" >&2
      diff -u "$MANIFEST" "$TMP_AFTER" >&2 || true
      exit 2
    fi
    echo "[OK] Test suite integrity verified (0 tampering detected)"
    ;;
  *)
    echo "Usage: $0 <tests_dir> <lock|verify> [manifest_path]" >&2
    exit 1
    ;;
esac
