# Signalbox Worker — Fix Backlog

Planning-only internal tool repository, registered under `tool_repos`. Evidence inspected 2026-12-05 in the owned onboarding worktree; portfolio audit and publication are owned by the coordinating parent session and have not been claimed here. APP-* store-app, Firebase, IAP and marketing enrollment do not follow from tool registration. `standards/repo.md` applies; `standards/all.md` addresses registered public products, not these tool subjects.

Only applicable open findings appear below. Root tracking documents and semver are being seeded in this change; their staged/landed checks are still required. Do not add dummy tests or source during a planning-only task to conceal the real test-entry-point gap.

## P2 — Correctness and reproducibility

### `REPO-05` · A runnable test entry point has not been built

**State:** ❌

**Evidence:** `test/run.sh` is absent; there is no source implementation or `.gitlab-ci.yml`. The repository is explicitly planning only (`README.md`).

**Fix:** S-01 creates an executable entry point that runs meaningful Worker tests once the native skeleton exists. Any later CI pipeline must invoke that entry point. CI setup is implementation work, not this onboarding task.

**Done when:** `test/run.sh` exists at the repo root, is executable, and when `.gitlab-ci.yml` exists its `script` section references `test/run.sh`.

## Verification required

| Rule | State | What is unverified, and how to verify it |
|---|---|---|

## No rule yet

| Rule | State | Current evidence and next action |
|---|---|---|
| — | ❓ | Internal per-user service installation, hardened runtime/entitlement review, secure pairing, owned cache/process cleanup and real-host lifecycle are unimplemented. APP-* distribution rules are outside this tool subject; retain explicit native installation/lifecycle acceptance in S-02 and S-13 rather than claiming a store audit covers it. External notarization/release uploads are outside this planning task. |
