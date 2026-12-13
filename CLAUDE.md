# Signalbox Worker — Agent guidance

Outside contributors and their agents: start with [CONTRIBUTING.md](CONTRIBUTING.md). The lease, BuildDrive, `~/.claude/scripts` and push-to-`master` rules below are the maintainer's machine rules; `test/run.sh` runs without them, and outside work lands by pull request.

## State and authority

This repository has verified S-01 fixture, S-02 signed per-user lifecycle and S-03 fixture-backed native pairing foundations; real paired-host acceptance and execution remain pending. S-04 read-only readiness is landed with Core 1.1 and the authoritative observation adapter integrated; read docs/READINESS.md before changing it. S-05 one-simulator admission is landed with Core 1.2 and the pinned lease backend's worker-service operation; read docs/ADMISSION.md before changing it. Admission stays unavailable in production until host enrolment exists, and no real host has been observed. S-06 artifact admission is landed against synthetic local packages; read docs/ARTIFACTS.md before changing it. Nothing in the service calls the receiver yet, because Core has no committed artifact offer or chunk contract. S-07 unit execution is landed as the native owner around the verifier's execution adapter, exercised only with recorded invocations; read docs/EXECUTION.md before changing it. The adapter is not linked: under D-05 its one script, `claude-config` `scripts/worker-unit-executor.py`, is started as a child process pinned by exact digest (`UnitExecutorChild`), exercised only with the adapter's own recorded dialogues and a stand-in child. A change to that script, or to any file its table names, needs a reviewed re-pin here and re-copied dialogues, as D-04 says of the lease script. Nothing in the service constructs an executor or that child, no host has the script active or its engine prepared, and `executePartition` is still refused, so no Xcode test has been run by this product and the menu still says Execution disabled. S-08 receipts are landed: a finished attempt's evidence is collected into a receipt and sent through the Worker's own `ReceiptTransport` seam, exercised only with recorded invocations and a stand-in Studio; read docs/EVIDENCE.md before changing it. Core has no operation that carries a receipt and Control has no receipt endpoint, nothing in the service constructs a collector or an uploader, and no receipt has reached a real Studio; a receipt is one partition's observation and never a gate, landing or acceptance. S-15 is landed: every hello names this Mac with the machine its readiness reports carry plus an instance identifier kept across restarts, both read through `ReadinessService.workerIdentity`, and the pairing menu shows the machine's first eight characters; the endpoint contract in docs/INSTALLATION.md is what `signalbox-control:S-20` builds against, so change the hello and that section together. No Studio listener exists yet and no real Mac has shown the name. S-14 is landed: the menu action **Create this Mac's identity** asks the service to make a P-256 key, not exportable, and a hand-encoded self-signed certificate in the login Keychain under the label the dialer asks for, and the menu shows the key's fingerprint; read the identity paragraphs of docs/INSTALLATION.md before changing `LinkIdentity.swift`. No test may touch the login Keychain: use `MemoryLinkIdentityKeychain`, or a keychain file the test makes and deletes. No real Mac has made an identity. S-09 fencing and recovery is landed: `AuthoritySupervisor` owns Core's attempt authority and journals every change before it takes effect, a fenced attempt's receipt is withheld, and reconciling stops only a process that is provably still the recorded one; read docs/RECOVERY.md before changing it. Nothing in the service constructs a supervisor, no journal location is chosen, and S-31 recovers a prior reservation only through the pinned backend after verified cleanup. S-33 still owns service startup. S-10 pause, drain and stop is landed: `DrainController` sets Core's own admission mode through the supervisor, which journals it, so pausing new work, stopping the service after current work and stopping current work are three separate requests that outlive a restart; a draining service withdraws its waiting tickets and releases a reservation no attempt began before it asks `ServiceSupervisor.stopDrained` to stop; read docs/DRAIN.md before changing it. Nothing in the service constructs a drain controller, the installed menu still offers only Stop idle service, and no real service has been paused or stopped this way. The private lease script is pinned by exact digest (D-04), so a change to that script needs a reviewed re-pin here and re-recorded admission fixtures. S-12's first-look review set is landed: `InterfaceReview.states` names every fixture once and `tools/export-worker-snapshots.sh` draws them all with an index, so a new fixture must be added to that catalogue or its test fails; read docs/REVIEW.md before changing a native view. Text a person can select must be given to VoiceOver through `View.spoken`. Greg has not looked at the set, and his approval is recorded only in his own words in docs/REVIEW.md, never in code or by an agent. Read `SPEC.md`, `ROADMAP.md`, `SLICES.md`, `ROADMAP-LINKS.md`, [LANES.md](LANES.md), `DECISIONS.md` and `docs/INTEGRATION.md` before construction. Source paths and test names in briefs are proposed, not existing seams. The shared system authority is `../signalbox-core/docs/ARCHITECTURE.md`; consume its committed contracts rather than duplicating wire models. Mature lease/verifier adapters stay in `claude-config`. Control remains the Studio queue and aggregate-verdict authority.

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
