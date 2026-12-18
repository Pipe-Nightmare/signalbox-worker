# Signalbox Worker — Construction lanes

[Lane records](docs/lanes/) define ownership alongside the shared rules below. Readiness lists here record the state at the layout change. For current work, read the live slice and issue records.

**MVP first.** W1 owns S-43, then W0 owns S-44, S-45 and S-46 in sequence.
Reserve the shared service files with W0 before editing. Coordinate the private
run contract with signalbox-control S-109 and reuse the S-46 observation for B-10
there. Do not wait for Control S-12 or open a second pilot.

Use each slice’s Lane and Depends on cells for the live queue. The older assignments below are historical. W1 can begin host readiness or storage while W3 works on the menu. Only disjoint leaf work overlaps. W0 integrates shared paths serially and runs final rollout alone. The [integration order](docs/INTEGRATION.md#paired-construction) separates local replays from the real pilot.

Two first-link slices, S-14 and S-15, were added to W1 on 2026-12-08 under F-02 and were taken ahead of the other open slices. Both landed the same day. F-02 still has unsliced construction, named in ROADMAP-LINKS.md.

One palette slice, S-16, was added to W3 on 2026-12-09 under a new eighth feature, F-08: the Studio app's palette in the Worker's menu (D-06). It waited for `signalbox-control:S-26`, which landed on 2026-12-09 at `0b61300`, and S-16 landed the same day. How S-16 took the shared files is in the S-16 palette record below.

D-07 was ruled on 2026-12-09 and one further slice, S-17, was added to W3 under F-08 the same day: the Studio's status colours on the Worker's one simulator place and on the states that stop work. It landed after S-16 the same day, and F-08 has no unsliced construction left. How S-17 took the shared files is in the S-16 palette record below.

Seven menu slices, S-18 to S-24, were added to W3 on 2026-12-09 under a new ninth feature, F-09: a menu that leads with what this Mac is doing, cut from Greg's review of the real menu that day. They ran after S-17, one at a time, and all seven landed on 2026-12-09; S-22 also built F-01's Settings window. How they took the shared files is in the menu hierarchy record below.

## Assignment and order

| Lane | Ownership | Handoff |
|---|---|---|
| [W0](docs/lanes/W0.md) | Shared files and signed rollout | Serialize integration across lanes |
| [W1](docs/lanes/W1.md) | Readiness, storage, recovery and execution | Supply the signed client with service state |
| [W2](docs/lanes/W2.md) | Simulator UI | Wait for real unit and whole-gate evidence |
| [W3](docs/lanes/W3.md) | Native menu and Settings | Request W0 integration for shared capture paths |

## Issues

Every open row in ISSUES.md belongs to the lane that owns the paths its fix touches, and its evidence cell starts with `Lane <name>.`. An issue adds no scope to its lane and takes its lane's one worker like a slice. A path its fix needs outside that lane goes through the W0 integration route under "Shared-file handoff and conditional overlap". W1's service leaf files and their tests stayed with W1 at the S-10 handoff; only its named views passed to W3.

| Issue | Lane | Paths the fix touches | State |
|---|---|---|---|
| B-14 | W1 | `HeartbeatPublisher.swift`, `ControllerConnection.swift` and their tests in `Tests/WorkerTests/` | fixed; signalbox-control B-10 confirms on the live pair once the fixed Worker is installed |

### Cross-repository handoffs

- **`signalbox-control` B-10**, the Studio dropping a paired Worker that has been silent for 30 seconds, is this repository's B-14 (W1): the Worker sends nothing while a readiness observation runs. The fix has landed here: a link heartbeat every ten seconds from its own task, and context and snapshot requests answered from the last observation. The Control row stays open until the drop is shown not to recur on the live pair.

## Pending work by lane

Choose the lowest eligible ID within each lane, skipping unmet prerequisites. Use one owned branch and worktree per item. Check the individual records, other active branches and shared-file handoffs before claiming a slice.

## Concurrency

At most one worker per lane, and at most three workers in the repository: one each in W1, W2 and W3.

- **W1 beside W2 or W3**: allowed. W1's open issues touch W1's service leaf files and tests, which neither W2 nor W3 owns. If an item needs a shared or another lane's file (such as `docs/INSTALLATION.md`), name a W0 integration owner before that file is edited, as the S-10 handoff record requires, and the other lane does not edit that file meanwhile.
- **W2 beside W3**: only under the conditions in "Shared-file handoff and conditional overlap": the S-10 freeze holds, both edit disjoint leaf files, and a W0 integration owner is named. Otherwise run them one after the other.
- **W0 rollout (S-13)**: runs with no other lane active, because it depends on S-11 and S-12, owns the shared acceptance documents and may make rollout corrections anywhere.
- **Tracker records**: Workers update their own item records. Shared ownership changes coordinate with W0.

The [W1](docs/lanes/W1.md) and [W3](docs/lanes/W3.md) service and menu handoffs below extend the original S-10 freeze. A sole worker can hold W0 as in S-12. With concurrent workers, name one integration owner and pause overlap before changing frozen interfaces, shared files or their fixtures.

## Exclusive path ownership

All paths are proposed until their slices create them. Read each slice’s **Owns** field as well as this table. A named file wins over a directory description. A file outside the claimed slice’s scope requires a handoff before editing.

| Owner | Paths and boundaries |
|---|---|
| W0 integration owner | `SignalboxWorker.xcodeproj/**`; app/helper signing, entitlements, LaunchAgent configuration and target membership; `Apps/Worker/` app entry/composition and `Services/WorkerService/` service entry/composition; `Resources/Localizable.xcstrings` and any shared string catalogue; `test/run.sh`; `tools/run-worker.sh`; `tools/export-worker-snapshots.sh`; shared fixture clock/root/process/transport/executor seams and fixture transcript; dependency pins; common test support and snapshot fixture registry |
| W0 foundation / rollout | `Services/WorkerService/FixtureSession.swift`, `ServiceLifecycle.swift`; `Apps/Worker/ServiceConnection.swift`; `Tests/WorkerTests/FixtureSessionTests.swift`, `ServiceLifecycleTests.swift`, `RolloutTests.swift`; final `docs/INSTALLATION.md`, `docs/ACCEPTANCE.md`, `docs/REVIEW.md` integration |
| W1 until S-10 handoff | `PairingStore.swift`, `ControllerConnection.swift`, `LinkIdentity.swift`, `PairingFixture.swift`, `ReadinessCollector.swift`, `HeartbeatPublisher.swift`, `AdmissionCoordinator.swift`, `AdmissionFixture.swift`, `LeaseAdapter.swift`, `ArtifactReceiver.swift`, `ArtifactCache.swift`, `ArtifactFixture.swift`, `PartitionExecutor.swift`, `OwnedProcessRunner.swift`, `ExecutionFixture.swift`, `ResultCollector.swift`, `ReceiptUploader.swift`, `AuthoritySupervisor.swift`, `RecoveryJournal.swift`, `DrainController.swift`, and the adapter binding's `UnitExecutorChild.swift`, under `Services/WorkerService/`; `Apps/Worker/PairingView.swift`, `ReadinessView.swift`, `AdmissionView.swift`, `ArtifactView.swift`, `AttemptDetailView.swift`, `WorkerControls.swift`; their named S-03–S-10 test files, `LinkIdentityTests.swift` and `UnitExecutorChildTests.swift` in `Tests/WorkerTests/` |
| W2 | `Services/WorkerService/SimulatorUIExecutor.swift`; `Tests/WorkerTests/SimulatorUIAdmissionTests.swift`. Frozen executor/admission/service wiring may be changed only by W0 integration after a reviewed handoff. |
| W3 after S-10 handoff | Native layout/accessibility refinements in `Apps/Worker/` excluding the frozen entry/composition; `Tests/WorkerAppTests/InterfaceStateTests.swift`; slice-specific native capture output and review notes. W1’s named view files transfer to W3 only after S-10 lands. Shared catalogues, exporter and snapshot registry remain W0-owned. |
| W3 for S-16 | New `Apps/Worker/Palette.swift`, `Tests/WorkerAppTests/PaletteTests.swift` and `Resources/Palette/studio-palette.json`; the new palette colour sets under `Resources/Assets.xcassets/`, which no row allocated before (`AppIcon`, `SignalboxLogo` and `SignalboxMenuBar` are not W3's and do not change); colour only in the native views W3 holds. The W0 files S-16 needs are listed in the S-16 palette record. |

W1 may change its own leaf files and named tests in sequence. Its broad `Apps/Worker/` references do not convey ownership of app entry points or project configuration. S-12’s broad UI/refinement ownership does not convey ownership of the service executor, shared catalogue, project or entry points. W0 integrates changes to those files; this clarifies existing scope without changing a brief.

## Shared-file handoff and conditional overlap

S-02’s landed receipt records the immutable foundation commit; docs/NATIVE-FOUNDATION.md records the actual app/service entry paths, catalogue paths, fixture/test support files and dependency revisions. Freeze those common files before W1 starts. W1 supplies any necessary entry/project/catalogue/test-seam change as an explicit integration request: base commit, exact path, required behaviour, symbols/string keys/target entries and scoped verification. W0 applies it serially in an integration window while the requesting lane stops editing the affected candidate, then hands back the landed revision. Integrate within the requesting slice before it can be complete; do not create placeholder APIs or defer tests.

At S-10 completion, W1 freezes service admission/execution/receipt interfaces and transfers its named native views to W3. Record the immutable base, exact allowed W2/W3 paths, acceptance evidence that makes S-11 eligible and who holds W0 integration ownership. Only then may W2 and W3 overlap on disjoint leaf files. They submit catalogue additions, project membership, common fixtures/exporter changes and shared documentation as W0 integration requests rather than editing them concurrently. If either needs an interface change, pause overlap and complete that handoff before resuming. If the native framework/project requires broad common-file edits or disjoint ownership cannot be demonstrated, run S-11 then S-12 serially.

W2 owns UI execution evidence for its slice; W3 owns native capture/review evidence for its slice. Keep each slice’s evidence in a separate BuildDrive evidence folder while overlap is active. W0 alone integrates shared `docs/INSTALLATION.md`, `docs/ACCEPTANCE.md` and `docs/REVIEW.md` changes from those evidence handoffs. Each slice worker must update its own completion row and the complete affected feature mappings/progress in `SLICES.md`, `ROADMAP.md` and `ROADMAP-LINKS.md` on its owned branch, reconciling completion in the same item commit. This narrow tracking exception conveys no source-file ownership. Serialize tracker landing/reconciliation with W0, preserve both slices on rebase and re-run the canonical checker; never change another slice’s record or acceptance without its evidence. Acceptance-document edits remain serial integration handoffs. A W0 integration window is not simultaneous W0 rollout and introduces no independent roadmap slice.

### S-10 handoff record

S-10 landed on 2026-12-08, built on base `be82ed75345449b8806de85a63bc8131cd55b3a7`; the immutable base for W2 and W3 is the commit that strikes S-10 in `SLICES.md`. From that commit W1's service admission, execution, receipt, recovery and drain interfaces are frozen, and W1's named views, `WorkerControls.swift` included, pass to W3. W2 may edit only `Services/WorkerService/SimulatorUIExecutor.swift` and `Tests/WorkerTests/SimulatorUIAdmissionTests.swift`; W3 only the native view files named above and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No acceptance evidence exists that makes S-11 eligible: no real unit partition and no paired whole gate has been accepted, so W2 stays idle. S-12's listed dependencies have landed. No W0 integration owner is recorded for the overlap; whoever dispatches the next slice assigns one before any shared file is edited.

### S-12 handoff record

S-12 landed on 2026-12-08, built on base `3944c41f605453183273be04d6579c61e2cea2d7`. Its worker held W3 and, as the only worker in the repository, applied the W0 integration itself; the shared paths it touched are listed in docs/NATIVE-FOUNDATION.md. W2 was idle throughout, so there was no overlap to serialise. The native views stay with W3 for any revision Greg asks for after his first look; a revision is a new item, not part of S-12. `docs/REVIEW.md` now exists and holds the review status and the place for Greg's response; S-13 integrates it with `docs/ACCEPTANCE.md` during rollout. No W0 integration owner is recorded for later work; whoever dispatches the next slice assigns one before any shared file is edited.

### Adapter binding handoff record

The execution seam's binding to the verifier's adapter (F-04, D-05) landed on 2026-12-08, built on base `4ad7490ad1a6a5a0c91e9c0f0912db0c3d03f856`. It was no slice: it delivered the first half of F-04's first `remaining` entry directly. Its worker was the only worker in the repository and applied the W0 integration itself; the shared paths it touched are listed in docs/NATIVE-FOUNDATION.md. W2 and W3 were idle. The frozen execution interface changed in one additive way: `ExecutionRefusal` gained `adapterUnavailable`, with its label, for an adapter that was never there to ask. No W0 integration owner is recorded for later work; whoever dispatches the next item assigns one before any shared file is edited.

### S-16 palette record

Recorded 2026-12-09, when S-16 was cut, and kept as the route for later revisions that take the same files. S-16 and S-17 both landed on 2026-12-09 (`af7a123`, `c9c9972`); each worker was the only one live in the repository and applied the W0 integration itself, as docs/NATIVE-FOUNDATION.md records with its immutable base. The S-12 record leaves the native views with W3 for a revision raised as a new item. S-16 is such an item, though it comes from the list of interface improvements Greg accepted on 2026-12-08 (D-06) and not from his first look, which he has not taken. W3 holds it.

S-16 needs six W0 files, for colour or membership only: `SignalboxWorker.xcodeproj/project.pbxproj` (membership of the two new Swift files and of the test bundle's palette record), `Apps/Worker/WorkerApp.swift` (the menu scene's own divider and Quit row), `Apps/Worker/WorkerMenu.swift`, `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu` only), `Apps/Worker/InterfaceReview.swift` (its two capture wrappers only) and `docs/REVIEW.md`. It leaves the other hub files alone: `Resources/Localizable.xcstrings`, because it adds no string; `tools/export-worker-snapshots.sh`, which already draws both appearances; and the snapshot registry `InterfaceReview.states`, because it adds no fixture.

It takes the six the way the S-12 worker and the adapter binding did. If its worker is the only worker live in the repository, that worker holds W0 for the slice, applies the edits itself, serially, and lists the shared paths it touched and its immutable base in docs/NATIVE-FOUNDATION.md. If another worker is live, whoever dispatches S-16 names a W0 integration owner first, as the S-12 record requires, and S-16's edits to the six go through that owner as the integration request described under "Shared-file handoff and conditional overlap". W2 has no path in common with S-16.

`signalbox-control` is read and never edited: the two repositories share no code, and this one keeps its own colour sets. S-16 is not eligible until `signalbox-control:S-26` has landed. This record implies no acceptance.

Added 2026-12-09, when D-07 was ruled and S-17 was cut. `signalbox-control:S-26` landed that day at `0b61300` with eleven roles, not the ten its brief listed: the eleventh, `heldText`, is what is written on the held colour, and it is what S-17 draws its held symbol in. S-17 takes the shared files the same way as S-16. It needs two of the six W0 files, `Apps/Worker/WorkerMenu.swift` (its `Occupancy unknown` line only) and `docs/REVIEW.md`, and lists them in docs/NATIVE-FOUNDATION.md. It adds no Swift file, so it leaves the project file alone, and like S-16 it leaves the string catalogue, the exporter and `InterfaceReview.states` alone. Its other paths are W3's: S-16's `Palette.swift` and `PaletteTests.swift`, `ReadinessView.swift`, `AdmissionView.swift` and `InterfaceStateTests.swift`. S-17 runs after S-16 in the same lane, never beside it, because both change the same views and tests.

### Menu hierarchy record

Recorded 2026-12-09, when S-18 to S-24 were cut, and kept as the route for later revisions that take the same files. All seven landed on 2026-12-09, from `2af058f` (S-18) to `d66c11c` (S-24); each worker was the only one live in the repository and applied the W0 integration itself, as docs/NATIVE-FOUNDATION.md records with its immutable base. Like S-16 and S-17, these are revisions W3 holds as new items, and they come from Greg's review of the real menu, not from his first look, which he has not taken.

They need more W0 files than the palette slices, because they add strings, fixtures and a scene: `Resources/Localizable.xcstrings` (every slice adds keys in all five locales), `Apps/Worker/InterfaceReview.swift` (`ServiceMenuFixture` gains fixtures in S-18 to S-21 and S-23, and S-22 a `settings` review kind, each with its `InterfaceReview.states` entries), `SignalboxWorker.xcodeproj/project.pbxproj` (S-18 to S-22 each add Swift files), `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu` only), `Apps/Worker/WorkerApp.swift` (S-22's Settings scene and S-24's footer), `Apps/Worker/WorkerMenu.swift` (S-24's width) and `docs/REVIEW.md`. S-23 also changes one frozen W1 test, `Tests/WorkerTests/ReadinessTests.swift`, in its label list only. The exporter needs no change: it draws whatever `--review-plan` lists.

They take these the way S-12, S-16 and S-17 did: a worker that is the only one live in the repository holds W0 for its slice, applies the edits itself, serially, and lists the shared paths it touched and its immutable base in docs/NATIVE-FOUNDATION.md; otherwise whoever dispatches it names a W0 integration owner first. They run after S-17 and never beside S-16, S-17 or each other. W2 shares no path with them. This record implies no acceptance.

## Cross-repository gates

Qualified `signalbox-core:S-01` through S-07 prerequisites and the semantic Control/claude-config boundaries remain those in [integration ownership](docs/INTEGRATION.md#dependency-order). Pin exact committed contracts before implementation. Local skeletons can use deterministic fake controllers; real mutual TLS, artifacts, unit and whole-gate acceptance require the corresponding landed Control/adapter endpoints. Core aggregate consumer acceptance is not a bootstrap dependency.

S-11 remains blocked by real-unit and paired whole-gate acceptance even when W2 is idle. W3 may prepare evidence while that host acceptance is pending, without claiming simulator UI readiness or Greg’s approval. S-13 waits for both lanes and each explicit real-host/human requirement. No app build, installation or runtime acceptance has been verified by assigning these lanes.

## Verification observations

[W1](docs/lanes/W1.md#verification-observations) owns the service sequence after enrolled readiness.
[W0](docs/lanes/W0.md#verification-observations) integrates shared files serially. Keep existing
rollout exclusivity and W2/W3 restrictions. Independent Core and Control fixture work can overlap.
Check the [external prerequisites](docs/INTEGRATION.md#verification-observations) on each claim.

## Work visibility pair

For [S-47](docs/slices/v1.0.1/S-47.md) then [S-48](docs/slices/v1.0.1/S-48.md)
only, reserve W3 and the serial W0 handoff together through verified landing.
Reserve both records and every path they name for edits. Under Apps/Worker this
includes MenuStatus.swift, ServiceConnection.swift, WorkerControls.swift,
SimulatorPlaceView.swift, MenuBarStatus.swift, WorkerApp.swift and ReadinessView.swift.
Include Tests/WorkerAppTests/MenuStatusTests.swift, Resources/Localizable.xcstrings
and any shared fixture or tracking edits. No overlapping assignment may use either
reservation. Recheck ownership before expanding scope. Follow the
[landing rules](CLAUDE.md#ordered-landing-exception) or keep single assignments.

During the preceding GitHub check, prepare a draft in the run directory using
`python3 ~/.claude/scripts/slice-handoff.py preview --repo "$REPO" --version v1.0.1 S-47 S-48 --previous-receipt "$RECEIPT" > "$RUN/worker-draft.json"`.
After confirmed landing fetch and repeat with `--recheck "$RUN/worker-draft.json"`
and a separate output. A draft reserves nothing. Read both records and recheck
dependencies, bounds, claims, worktrees and policy. Pass exact paths, selectors,
both acceptance plans, one relevant finding and evidence locations. Return one
receipt linking each checkpoint, checks, coverage, captures, gaps and landing.
Keep logs on disk. Compare calls, cache reads and writes, output, retries and
dispatch-to-merge time per accepted item including coordination and repairs.
