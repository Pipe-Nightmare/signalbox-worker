# Signalbox Worker — Agent guidance

Outside contributors and their agents: start with [CONTRIBUTING.md](CONTRIBUTING.md). The lease, BuildDrive, `~/.claude/scripts` and push-to-`master` rules below are the maintainer's machine rules; `test/run.sh` runs without them, and outside work lands by pull request.

## State and authority

This repository has verified S-01 fixture, S-02 signed per-user lifecycle and S-03 fixture-backed native pairing foundations; real paired-host acceptance and execution remain pending. S-04 read-only readiness is landed with Core 1.1 and the authoritative observation adapter integrated; read docs/READINESS.md before changing it. S-05 one-simulator admission is landed with Core 1.2 and the pinned lease backend's worker-service operation; read docs/ADMISSION.md before changing it. Admission stays unavailable in production until host enrolment exists, and no real host has been observed. S-44 owner setup is landed: `--service enrol`, `renew` and `enrolment` ask the signed service to write, renew or read the three private owner records the pinned scripts read (enrolment, adapter admission, execution owner). It never writes the capacity policy, and a replaced service binary is refused (`ownerChanged`) until the owner renews; read the owner setup section of docs/INSTALLATION.md before changing it. S-46 enrolled the paired MacBook on 2026-12-15 and, on a build of the B-15 fix, watched it stay linked with every report under 30 seconds old for ten minutes (docs/ACCEPTANCE.md, "Paired MacBook readiness"). The running Studio Control sends it no requirements yet; under D-13 the compatible requirements answer belongs to `signalbox-control:S-111`. S-06 artifact admission is landed against synthetic local packages; read docs/ARTIFACTS.md before changing it. S-34 receives a product on the paired route. S-07 unit execution is landed as the native owner around the verifier's execution adapter, exercised only with recorded invocations; read docs/EXECUTION.md before changing it. The adapter is not linked: under D-05 its one script, `claude-config` `scripts/worker-unit-executor.py`, is started as a child process pinned by exact digest (`UnitExecutorChild`), exercised only with the adapter's own recorded dialogues and a stand-in child. A change to that script, or to any file its table names, needs a reviewed re-pin here and re-copied dialogues, as D-04 says of the lease script. S-35 constructs the executor for an authenticated unit order with explicit local permission. S-45 makes that permission real: `--service permit <request>`, `permission` and `revoke` ask the signed service to install, read or remove one private owner permission (`worker-unit-permission.json`) binding installation, repository, run, candidate, attempt and product; it is read for every order, spent on one launch, and revoking it fences the attempt it launched. Read the unit permission section of docs/EXECUTION.md before changing it. No real Mac holds a permission, legacy `executePartition` stays refused and no real host has executed work. S-08 receipts are landed: a finished attempt's evidence is collected into a receipt and sent through the Worker's own `ReceiptTransport` seam, exercised only with recorded invocations and a stand-in Studio; read docs/EVIDENCE.md before changing it. S-36 connects collection and the journaled uploader to Core 1.6 after a paired order. A checkpoint can resume only while the Studio retains current authority. Full Studio link loss fences the attempt. No receipt has reached a real Studio; a receipt is one partition's observation and never a gate, landing or acceptance. S-15 is landed: every hello names this Mac with the machine its readiness reports carry plus an instance identifier kept across restarts, both read through `ReadinessService.workerIdentity`, and the pairing menu shows the machine's first eight characters; the endpoint contract in docs/INSTALLATION.md is what `signalbox-control:S-20` builds against, so change the hello and that section together. No Studio listener exists yet and no real Mac has shown the name. S-14 is landed: the menu action **Create this Mac's identity** asks the service to make a P-256 key, not exportable, and a hand-encoded self-signed certificate in the login Keychain under the label the dialer asks for, and the menu shows the key's fingerprint; read the identity paragraphs of docs/INSTALLATION.md before changing `LinkIdentity.swift`. No test may touch the login Keychain: use `MemoryLinkIdentityKeychain`, or a keychain file the test makes and deletes. No real Mac has made an identity. S-09 fencing and recovery is landed: `AuthoritySupervisor` owns Core's attempt authority and journals every change before it takes effect, a fenced attempt's receipt is withheld, and reconciling stops only a process that is provably still the recorded one; read docs/RECOVERY.md before changing it. S-33 wires one supervisor to the owned journal and authenticated stream. Startup uses S-31 to recover prior reservations only through the pinned backend after verified cleanup. S-35 must reuse this supervisor and admission owner. S-10 pause, drain and stop is landed: `DrainController` sets Core's own admission mode through the supervisor, which journals it, so pausing new work, stopping the service after current work and stopping current work are three separate requests that outlive a restart; a draining service withdraws its waiting tickets and releases a reservation no attempt began before it asks `ServiceSupervisor.stopDrained` to stop; read docs/DRAIN.md before changing it. S-37 binds the journaled drain owner to the signed local client for status, pause and resume. Collection and upload settle on that owner. S-38 shows signed service stages and offers Pause new work or Resume in the menu. Settings keeps Stop idle service. S-39 offers distinct signed stops. Keep the service lifetime and exact attempt checks. Drain waits for admission and evidence settlement. A recorded drain needs explicit Resume or installation. No real service has been paused or stopped this way. The private lease script is pinned by exact digest (D-04), so a change to that script needs a reviewed re-pin here and re-recorded admission fixtures. S-12's first-look review set is landed: `InterfaceReview.states` names every fixture once and `tools/export-worker-snapshots.sh` draws them all with an index, so a new fixture must be added to that catalogue or its test fails; read docs/REVIEW.md before changing a native view. Text a person can select must be given to VoiceOver through `View.spoken`. Greg has not looked at the set, and his approval is recorded only in his own words in docs/REVIEW.md, never in code or by an agent. Read `SPEC.md`, `ROADMAP.md`, `SLICES.md`, `ROADMAP-LINKS.md`, [LANES.md](LANES.md), `DECISIONS.md` and `docs/INTEGRATION.md` before construction. Source paths and test names in briefs are proposed, not existing seams. The shared system authority is `../signalbox-core/docs/ARCHITECTURE.md`; consume its committed contracts rather than duplicating wire models. Mature lease/verifier adapters stay in `claude-config`. Control remains the Studio queue and aggregate-verdict authority.

## Boundaries

One simulator globally on the initial 16 GB Worker, including local unmanaged use. Never compile, resolve packages, push branches, drive macOS pointer UI or dispatch physical-device work remotely. Closing the menu app must not stop its per-user service. Never claim a fixture, scoped partition, build or agent inspection proves whole-gate, host, lifecycle or visual acceptance. Runtime operations remain off until their implementation and opt-in gates are proved.

## Construction and verification

Use an owned worktree under configured BuildDrive storage. Pin exact sibling dependency commits when implementing and preserve ownership of shared leases, process groups and cache roots. S-01 provides the app-hosted Swift Testing target, executable `test/run.sh`, and `tools/run-worker.sh` / `tools/export-worker-snapshots.sh` launchers. Read docs/NATIVE-FOUNDATION.md for the exact pinned Core dependency, permanent seams, native export contract and W0 foundation freeze; docs/INSTALLATION.md documents the signed service.

Native app verification uses `~/.claude/scripts/verify-app.sh --repo <owned-worktree>` once supported. Standalone Swift builds/tests use `~/.claude/scripts/build-lease.sh --reason verify --label <scope> -- ...`; UI tests take the UI gate first. Use scoped checks during iteration and one required landing gate after the final source edit. Docs-only ranges run no build or app gate. Keep ordinary admission tickets; diagnose waits rather than cancelling/requeueing them. Headless native snapshot export is distinct from pointer-driving UI tests and from Greg’s first-look approval.

## Tracking and acceptance

Keep local IDs permanent; external dependencies are qualified by repository. Reconcile `ROADMAP-LINKS.md` with the canonical `app-standards/hooks/roadmap-links.rb` after every completion. Separate implemented, landed, real-unit accepted, whole-gate accepted, simulator-UI accepted, lifecycle accepted and Greg-approved visual states. Put actual host evidence and dependency commit identities in `docs/ACCEPTANCE.md`; it holds the pending admission, artifact and real-unit checklists only, because no acceptance has happened. No release/upload is part of these slices.


## Tracker records

Use the version directories in [SLICES.md](SLICES.md) and the record directories for
[issues](docs/issues/), [decisions](docs/decisions/) and [lanes](docs/lanes/).
In an implementation pull request, mark the slice landed or strike the issue ID in
its record. Keep completed briefs and closed issue records in place. Read readiness from the item
records and the existing dependency and concurrency rules. The lane snapshots record
historical assignments. Edit lane ownership only when it changes. Run the canonical
roadmap check and use `roadmap-links.rb --render` for current progress. Change the roadmap
and its mappings when the plan, feature mapping or acceptance record changes.

## Landing

Every change lands by pull request: `master` is protected, refuses direct and force pushes, and
merges only a pull request whose CI `test` check has passed. No approving review is required. After
the authorized change and its proportionate checks, commit only owned paths on a branch in the
owned worktree, fetch, rebase onto `origin/master` and push the branch. Open one pull request per
slice or issue against `master`, titled as a Conventional Commit ending in its ID, listing the
checks run, then merge it yourself with `gh pr merge <n> --squash --auto`, which squash-merges once
the check passes. A change has landed when its pull request shows merged and its merge commit is on
`origin/master`; a queued auto-merge is not landed. If CI fails, fix the branch and push again.
Never bypass the protection, never force push, and never edit or merge in the primary checkout.
Docs-only ranges need no local build; the CI check still runs.
Cross-repository consumer changes land after their shared prerequisites, with every affected
repo’s proof retained. Planning onboarding publication is coordinated by the parent session;
assigned planning workers do not commit or push independently.
An outside pull request lands the same way once the gate passes on its branch: merge that pull request through GitHub rather than pushing its commits.

### Ordered landing exception

Only S-47 then S-48 may share a pull request in a v1.0.1 multi-slice run.
Require the same order in fetched [policy](docs/landing-pairs.json) and the
[reservation](LANES.md#work-visibility-pair). Otherwise take a single eligible item.
Both must be open, unclaimed, in scope and within budget, S-47 next eligible,
and every dependency outside the pair landed. Keep single requests single.

One fresh worker, branch and pull request titled as a Conventional Commit ending
in (S-47, S-48). Commit each separately with its tracker record, tests, coverage,
demonstration and evidence. Checkpoint S-47 before measuring S-48 against it.
On the final tree recheck affected behaviour of both, including their captures,
run the full local gate and require GitHub’s test check. Verify the squash merge
on fetched master before counting either. Count two independent outcomes.
If S-48 blocks, preserve it separately. Confirm S-47 stands alone, verify and
land that checkpoint separately in a fresh owned checkout. Recheck eligibility
before resuming S-48. Never mark an incomplete member landed.
