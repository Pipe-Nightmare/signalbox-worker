# Signalbox Worker — Fix Backlog

Internal tool repository with a native fixture foundation, registered under `tool_repos`. First portfolio audit completed 2026-12-05 against published commit `ab2b80876f143c06143441a3e17cda6dbd17009a` in the primary clone. The audit reported REPO-01/02/03/04/07 passing and REPO-05 failing. Full audit evidence: `/Users/greg/BuildDrive/evidence/signalbox-onboarding-20261205/audit.json` (`repos.signalbox-worker`). No app build, installation or runtime acceptance was checked. APP-* store-app, Firebase, IAP and marketing enrollment do not follow from tool registration. `standards/repo.md` applies; `standards/all.md` addresses registered public products, not these tool subjects.

Only applicable open findings appear below. Root tracking documents and semver passed that first audit. S-01 adds a meaningful executable native test entry point; it does not add a CI pipeline or claim live service acceptance.

## Open findings

None locally after S-01. REPO-05’s exact Check is satisfied: root `test/run.sh` exists and is executable; no `.gitlab-ci.yml` exists. The entry point ran the actual native app build and seven behavioural tests with final exit 0, not a placeholder command. Source coverage is 214/224 executable lines; real-host/product acceptance remains separate. The first portfolio audit above is historical; the parent refreshes the portfolio status after landing.

## Verification required

| Rule | State | What is unverified, and how to verify it |
|---|---|---|

## No rule yet

| Rule | State | Current evidence and next action |
|---|---|---|
Internal per-user service installation, hardened runtime/entitlement review, secure pairing, owned cache/process cleanup and real-host lifecycle remain planned product construction/acceptance in S-02–S-13 and ROADMAP-LINKS.md. This is a scope note, not an additional open standards finding. APP-* distribution rules are outside this tool subject, so store audit does not prove those requirements. External notarization/release uploads remain outside this planning task.
