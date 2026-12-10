# AGENTS.md

Read this index before starting work, then load only the sub-documents needed for the current task.

## 1. Core Commands
- Baseline smoke check: `bash ./init.sh`
- Fast static check: `npm run typecheck && npm run lint` (replace with your project command)
- Targeted tests: `npm test -- <path>` (replace with your test runner)

## 2. Document Index (Load On Demand)
- Layer architecture & import boundaries: `ARCHITECTURE.md`
- Module design notes: `docs/design-docs/`
- Active plans & decisions: `docs/exec-plans/`
- Feature acceptance contract: `feature_list.json`
- Cross-session handoff log: `claude-progress.txt`

## 3. Hard Boundaries (Enforced With Hooks & Linters)
- Claim only 1 item with `"passes": false` from `feature_list.json` per session.
- Never delete items, rewrite `steps`, or weaken test assertions; set `"passes": true` only after every step passes end-to-end.
- Follow the one-way dependency order in `ARCHITECTURE.md`; fix layer violations instead of bypassing checks.
- Before ending a session, pass `bash ./init.sh`, make an atomic Git commit, and append a handoff entry to `claude-progress.txt`.

## 4. Session Startup Order
1. Run `git status` and read `claude-progress.txt` and `feature_list.json`.
2. Run `bash ./init.sh` to confirm the baseline is green (fix baseline regressions first).
3. Implement and verify a single feature, then commit and log the handoff.
