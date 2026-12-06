# Signalbox Worker — Fix Backlog

Planning-only internal tool repository, registered under `tool_repos`. First portfolio audit completed 2026-12-05 against published commit `ab2b80876f143c06143441a3e17cda6dbd17009a` in the primary clone. The audit reported REPO-01/02/03/04/07 passing and REPO-05 failing. Full audit evidence: `/Users/greg/BuildDrive/evidence/signalbox-onboarding-20261205/audit.json` (`repos.signalbox-worker`). No app build, installation or runtime acceptance was checked. APP-* store-app, Firebase, IAP and marketing enrollment do not follow from tool registration. `standards/repo.md` applies; `standards/all.md` addresses registered public products, not these tool subjects.

Only applicable open findings appear below. Root tracking documents and semver passed that first audit; this lane-planning change still requires its own document checks. Do not add dummy tests or source during a planning-only task to conceal the real test-entry-point gap.

## P2 — Correctness and reproducibility

### `REPO-05` · A runnable test entry point has not been built

**State:** ❌

**Evidence:** First audit at `ab2b808` reported exactly: “no test/run.sh at the repo root”. The S-01 local candidate now contains executable `test/run.sh` and meaningful native behavioural tests; `.gitlab-ci.yml` remains absent. The path/executable portion of the exact Check is locally satisfied, but native test execution/coverage and candidate landing remain inconclusive. The finding is retained until that candidate is verified and landed. The repository is explicitly planning only (`README.md`).

**Fix:** S-01 creates an executable entry point that runs meaningful Worker tests once the native skeleton exists. Any later CI pipeline must invoke that entry point. CI setup is implementation work, not this onboarding task.

**Done when:** `test/run.sh` exists at the repo root, is executable, and when `.gitlab-ci.yml` exists its `script` section references `test/run.sh`.

## Verification required

| Rule | State | What is unverified, and how to verify it |
|---|---|---|

## No rule yet

| Rule | State | Current evidence and next action |
|---|---|---|
Internal per-user service installation, hardened runtime/entitlement review, secure pairing, owned cache/process cleanup and real-host lifecycle remain planned product construction/acceptance in S-02–S-13 and ROADMAP-LINKS.md. This is a scope note, not an additional open standards finding. APP-* distribution rules are outside this tool subject, so store audit does not prove those requirements. External notarization/release uploads remain outside this planning task.
