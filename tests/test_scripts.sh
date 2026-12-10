#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BOOTSTRAP="${REPO_ROOT}/bootstrap.sh"
VERIFY_INTEGRITY="${REPO_ROOT}/template/scripts/verify-test-integrity.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS_COUNT=0

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="$3"
  if [[ "$expected" != "$actual" ]]; then
    echo "[FAIL] ${msg}: expected '${expected}', got '${actual}'" >&2
    exit 1
  fi
}

assert_file() {
  local path="$1"
  if [[ ! -f "$path" ]]; then
    echo "[FAIL] Expected file to exist: ${path}" >&2
    exit 1
  fi
}

assert_not_exists() {
  local path="$1"
  if [[ -e "$path" ]]; then
    echo "[FAIL] Expected path NOT to exist: ${path}" >&2
    exit 1
  fi
}

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  echo "[PASS] $1"
}

# ---------------------------------------------------------------------------
# 1. verify-test-integrity.sh tests
# ---------------------------------------------------------------------------
"$VERIFY_INTEGRITY" --help >/dev/null
pass "verify-test-integrity.sh --help"

T_DIR="${TMP_ROOT}/suite"
EXT_DIR="${TMP_ROOT}/external-manifests"
mkdir -p "${T_DIR}/sub" "$EXT_DIR"
printf 'assert True\n' > "${T_DIR}/test_a.py"
printf 'assert 1 + 1 == 2\n' > "${T_DIR}/sub/test_b.py"

MANIFEST="${EXT_DIR}/run1.sha256"
"$VERIFY_INTEGRITY" "$T_DIR" lock "$MANIFEST" >/dev/null
assert_file "$MANIFEST"
"$VERIFY_INTEGRITY" "$T_DIR" verify "$MANIFEST" >/dev/null
pass "verify-test-integrity.sh lock & verify clean"

# Env var mode (HARNESS_MANIFEST)
HARNESS_MANIFEST="${EXT_DIR}/env-run.sha256" "$VERIFY_INTEGRITY" "$T_DIR" lock >/dev/null
HARNESS_MANIFEST="${EXT_DIR}/env-run.sha256" "$VERIFY_INTEGRITY" "$T_DIR" verify >/dev/null
pass "verify-test-integrity.sh works via HARNESS_MANIFEST env var"

# Tamper by editing a test file -> exit 2
printf 'assert True  # weakened\n' > "${T_DIR}/test_a.py"
set +e
TAMPER_OUT="$("$VERIFY_INTEGRITY" "$T_DIR" verify "$MANIFEST" 2>&1)"
TAMPER_RC=$?
set -e
assert_eq "2" "$TAMPER_RC" "tampered file exit code"
[[ "$TAMPER_OUT" == *"[BLOCKED]"* ]] || { echo "[FAIL] Missing [BLOCKED] in output" >&2; exit 1; }
pass "verify-test-integrity.sh detects modified test file (exit 2)"

# Restore original and tamper by adding a file -> exit 2
printf 'assert True\n' > "${T_DIR}/test_a.py"
printf 'extra\n' > "${T_DIR}/test_extra.py"
set +e
"$VERIFY_INTEGRITY" "$T_DIR" verify "$MANIFEST" >/dev/null 2>&1
ADD_RC=$?
set -e
assert_eq "2" "$ADD_RC" "added file exit code"
rm -f "${T_DIR}/test_extra.py"
pass "verify-test-integrity.sh detects added test file (exit 2)"

# Tamper by deleting a file -> exit 2
rm -f "${T_DIR}/sub/test_b.py"
set +e
"$VERIFY_INTEGRITY" "$T_DIR" verify "$MANIFEST" >/dev/null 2>&1
DEL_RC=$?
set -e
assert_eq "2" "$DEL_RC" "deleted file exit code"
pass "verify-test-integrity.sh detects deleted test file (exit 2)"

# Empty directory safety (must not hang or fail)
EMPTY_DIR="${TMP_ROOT}/empty-tests"
mkdir -p "$EMPTY_DIR"
EMPTY_MANIFEST="${EXT_DIR}/empty.sha256"
"$VERIFY_INTEGRITY" "$EMPTY_DIR" lock "$EMPTY_MANIFEST" >/dev/null
"$VERIFY_INTEGRITY" "$EMPTY_DIR" verify "$EMPTY_MANIFEST" >/dev/null
pass "verify-test-integrity.sh handles empty directory safely"

# Missing manifest argument & env var -> non-zero
set +e
env -u HARNESS_MANIFEST "$VERIFY_INTEGRITY" "$EMPTY_DIR" verify >/dev/null 2>&1
NO_MANIFEST_RC=$?
set -e
[[ "$NO_MANIFEST_RC" -ne 0 ]] || { echo "[FAIL] Expected failure when manifest not specified" >&2; exit 1; }
pass "verify-test-integrity.sh requires external manifest path"

# ---------------------------------------------------------------------------
# 2. bootstrap.sh --verify directly on template/
# ---------------------------------------------------------------------------
"$BOOTSTRAP" --help >/dev/null
"$BOOTSTRAP" --verify --target "${REPO_ROOT}/template" >/dev/null
pass "bootstrap.sh --verify passes directly on template/"

# ---------------------------------------------------------------------------
# 3. bootstrap.sh --dry-run, install, idempotent skip, --verify, init.sh
# ---------------------------------------------------------------------------
DRY_TARGET="${TMP_ROOT}/dry-repo"
mkdir -p "$DRY_TARGET"
"$BOOTSTRAP" --target "$DRY_TARGET" --dry-run >/dev/null
assert_eq "0" "$(find "$DRY_TARGET" -mindepth 1 | wc -l | tr -d ' ')" "dry-run must not write files"
pass "bootstrap.sh --dry-run makes zero filesystem changes"

FULL_TARGET="${TMP_ROOT}/full-repo"
mkdir -p "$FULL_TARGET"
"$BOOTSTRAP" --target "$FULL_TARGET" >/dev/null

# Verify every template file was copied
while IFS= read -r -d '' tmpl_file; do
  rel="${tmpl_file#${REPO_ROOT}/template/}"
  assert_file "${FULL_TARGET}/${rel}"
done < <(find "${REPO_ROOT}/template" -type f -print0)

# Verify executable permissions preserved
for exe in init.sh .claude/hooks/pre_bash_guard.py .claude/hooks/stop_quality_gate.py scripts/verify-test-integrity.sh; do
  [[ -x "${FULL_TARGET}/${exe}" ]] || { echo "[FAIL] Not executable: ${exe}" >&2; exit 1; }
done
pass "bootstrap.sh full install copies all template files with executable bits"

# init.sh baseline check inside installed repo
INIT_OUT="$(cd "$FULL_TARGET" && bash ./init.sh)"
[[ "$INIT_OUT" == *"Pending features: 2/2"* ]] || { echo "[FAIL] Unexpected init.sh output: ${INIT_OUT}" >&2; exit 1; }
pass "init.sh runs cleanly in installed repo and prints pending count"

# init.sh handles pyproject.toml gracefully
printf '[project]\nname = "demo"\n' > "${FULL_TARGET}/pyproject.toml"
(cd "$FULL_TARGET" && bash ./init.sh >/dev/null)
rm -f "${FULL_TARGET}/pyproject.toml"
pass "init.sh handles pyproject.toml gracefully"

# bootstrap.sh --verify against installed repo
"$BOOTSTRAP" --verify --target "$FULL_TARGET" >/dev/null
pass "bootstrap.sh --verify passes on installed repo"

# Re-run without --force preserves existing user edits
printf '# custom user agents\n' > "${FULL_TARGET}/AGENTS.md"
"$BOOTSTRAP" --target "$FULL_TARGET" >/dev/null
assert_eq "# custom user agents" "$(cat "${FULL_TARGET}/AGENTS.md")" "re-run without --force must preserve edits"
assert_not_exists "${FULL_TARGET}/.harness-backup"
pass "bootstrap.sh skips existing files safely without --force"

# ---------------------------------------------------------------------------
# 4. bootstrap.sh --force backup & --restore
# ---------------------------------------------------------------------------
FORCE_OUT="$("$BOOTSTRAP" --target "$FULL_TARGET" --only rules --force)"
BACKUP_PATH="$(printf '%s\n' "$FORCE_OUT" | sed -n 's/^\[backup\] //p')"
[[ -n "$BACKUP_PATH" && -d "$BACKUP_PATH" ]] || { echo "[FAIL] Backup dir not created: ${FORCE_OUT}" >&2; exit 1; }
assert_eq "# custom user agents" "$(cat "${BACKUP_PATH}/AGENTS.md")" "backup must store original file"
[[ "$(cat "${FULL_TARGET}/AGENTS.md")" != "# custom user agents" ]] || { echo "[FAIL] --force did not overwrite AGENTS.md" >&2; exit 1; }
pass "bootstrap.sh --force creates timestamped backup before overwriting"

# Dry-run restore must not modify file
"$BOOTSTRAP" --target "$FULL_TARGET" --restore "$BACKUP_PATH" --dry-run >/dev/null
[[ "$(cat "${FULL_TARGET}/AGENTS.md")" != "# custom user agents" ]] || { echo "[FAIL] --restore --dry-run modified file" >&2; exit 1; }

# Real restore recovers original content
"$BOOTSTRAP" --target "$FULL_TARGET" --restore "$BACKUP_PATH" >/dev/null
assert_eq "# custom user agents" "$(cat "${FULL_TARGET}/AGENTS.md")" "restore must recover original AGENTS.md"
pass "bootstrap.sh --restore recovers backed-up files"

# ---------------------------------------------------------------------------
# 5. bootstrap.sh --only layer isolation & invalid layer rejection
# ---------------------------------------------------------------------------
RULES_TARGET="${TMP_ROOT}/rules-only"
mkdir -p "$RULES_TARGET"
"$BOOTSTRAP" --target "$RULES_TARGET" --only rules >/dev/null
assert_file "${RULES_TARGET}/AGENTS.md"
assert_file "${RULES_TARGET}/CLAUDE.md"
assert_file "${RULES_TARGET}/ARCHITECTURE.md"
assert_not_exists "${RULES_TARGET}/init.sh"
assert_not_exists "${RULES_TARGET}/.claude/settings.json"
assert_not_exists "${RULES_TARGET}/scripts/verify-test-integrity.sh"
pass "bootstrap.sh --only rules installs only rules layer"

COMBO_TARGET="${TMP_ROOT}/combo-only"
mkdir -p "$COMBO_TARGET"
"$BOOTSTRAP" --target "$COMBO_TARGET" --only state,eval-guard >/dev/null
assert_file "${COMBO_TARGET}/init.sh"
assert_file "${COMBO_TARGET}/feature_list.json"
assert_file "${COMBO_TARGET}/scripts/verify-test-integrity.sh"
assert_not_exists "${COMBO_TARGET}/AGENTS.md"
assert_not_exists "${COMBO_TARGET}/.claude/settings.json"
pass "bootstrap.sh --only state,eval-guard installs selected layers"

set +e
"$BOOTSTRAP" --target "$COMBO_TARGET" --only invalid-layer >/dev/null 2>&1
BAD_LAYER_RC=$?
set -e
[[ "$BAD_LAYER_RC" -ne 0 ]] || { echo "[FAIL] Invalid --only layer should fail" >&2; exit 1; }
pass "bootstrap.sh rejects invalid --only layer"

echo "All ${PASS_COUNT} shell tests passed."
