# Signalbox Worker — Agent guidance

## State and authority

This repository has verified S-01 fixture, S-02 signed per-user lifecycle and S-03 fixture-backed native pairing foundations; real paired-host acceptance and execution remain pending. S-04 read-only readiness is landed with Core 1.1 and the authoritative observation adapter integrated; read docs/READINESS.md before changing it. S-05 one-simulator admission is landed with Core 1.2 and the pinned lease backend's worker-service operation; read docs/ADMISSION.md before changing it. Admission stays unavailable in production until host enrolment exists, and no real host has been observed. S-06 artifact admission is landed against synthetic local packages; read docs/ARTIFACTS.md before changing it. Nothing in the service calls the receiver yet, because Core has no committed artifact offer or chunk contract. The private lease script is pinned by exact digest (D-04), so a change to that script needs a reviewed re-pin here and re-recorded admission fixtures. Read `SPEC.md`, `ROADMAP.md`, `SLICES.md`, `ROADMAP-LINKS.md`, [LANES.md](LANES.md), `DECISIONS.md` and `docs/INTEGRATION.md` before construction. Source paths and test names in briefs are proposed, not existing seams. The shared system authority is `../signalbox-core/docs/ARCHITECTURE.md`; consume its committed contracts rather than duplicating wire models. Mature lease/verifier adapters stay in `claude-config`. Control remains the Studio queue and aggregate-verdict authority.

## Boundaries

One simulator globally on the initial 16 GB Worker, including local unmanaged use. Never compile, resolve packages, push branches, drive macOS pointer UI or dispatch physical-device work remotely. Closing the menu app must not stop its per-user service. Never claim a fixture, scoped partition, build or agent inspection proves whole-gate, host, lifecycle or visual acceptance. Runtime operations remain off until their implementation and opt-in gates are proved.

## Construction and verification

Use an owned worktree under configured BuildDrive storage. Pin exact sibling dependency commits when implementing and preserve ownership of shared leases, process groups and cache roots. S-01 provides the app-hosted Swift Testing target, executable `test/run.sh`, and `tools/run-worker.sh` / `tools/export-worker-snapshots.sh` launchers. Read docs/NATIVE-FOUNDATION.md for the exact pinned Core dependency, permanent seams, native export contract and W0 foundation freeze; docs/INSTALLATION.md documents the signed service.

Native app verification uses `~/.claude/scripts/verify-app.sh --repo <owned-worktree>` once supported. Standalone Swift builds/tests use `~/.claude/scripts/build-lease.sh --reason verify --label <scope> -- ...`; UI tests take the UI gate first. Use scoped checks during iteration and one required landing gate after the final source edit. Docs-only ranges run no build or app gate. Keep ordinary admission tickets; diagnose waits rather than cancelling/requeueing them. Headless native snapshot export is distinct from pointer-driving UI tests and from Greg’s first-look approval.

## Tracking and acceptance

Keep local IDs permanent; external dependencies are qualified by repository. Reconcile `ROADMAP-LINKS.md` with the canonical `app-standards/hooks/roadmap-links.rb` after every completion. Separate implemented, landed, real-unit accepted, whole-gate accepted, simulator-UI accepted, lifecycle accepted and Greg-approved visual states. Put actual host evidence and dependency commit identities in `docs/ACCEPTANCE.md`; it holds the pending admission and artifact checklists only, because no acceptance has happened. No release/upload is part of these slices.

## Landing

This repo has no merge queue. From the owned worktree, commit only the authorized item, fetch origin, rebase origin/master and push HEAD:refs/heads/master. Fetch again and require `git rev-list --count origin/master..HEAD` to print 0. Never force-push master or edit the shared primary checkout. Cross-repository consumer changes land after their shared prerequisites, with every affected repo’s proof retained. Planning onboarding publication is coordinated by the parent session; assigned planning workers do not commit or push independently.
