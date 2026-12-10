#!/usr/bin/env bash
set -euo pipefail

echo "[init] 1/3 Checking workspace dependencies and feature contract..."
command -v jq >/dev/null 2>&1 || { echo "[init] Missing jq. Install jq first." >&2; exit 1; }

if [[ ! -f feature_list.json ]]; then
  echo "[init] Missing feature_list.json in $(pwd)." >&2
  exit 1
fi

jq -e '
  type == "array"
  and length > 0
  and all(
    .[];
    type == "object"
    and has("id") and (.id | type == "string" and length > 0)
    and has("category") and (.category | type == "string" and length > 0)
    and has("description") and (.description | type == "string" and length > 0)
    and has("steps") and (.steps | type == "array" and length > 0)
    and has("passes") and (.passes | type == "boolean")
  )
' feature_list.json >/dev/null || {
  echo "[init] Invalid feature_list.json schema." >&2
  exit 1
}

echo "[init] 2/3 Running optional fast static checks..."
if [[ -f package.json ]] && jq -e '.scripts.typecheck? | type == "string"' package.json >/dev/null 2>&1; then
  npm run --silent typecheck
fi

if [[ -f pyproject.toml ]]; then
  if command -v ruff >/dev/null 2>&1; then
    ruff check .
  else
    echo "[init] pyproject.toml detected (install ruff or configure your Python check in init.sh)."
  fi
fi

echo "[init] 3/3 Counting pending features..."
PENDING="$(jq '[.[] | select(.passes == false)] | length' feature_list.json)"
TOTAL="$(jq 'length' feature_list.json)"
echo "[init] Baseline OK. Pending features: ${PENDING}/${TOTAL}"
