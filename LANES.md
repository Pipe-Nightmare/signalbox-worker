# Signalbox Worker — Construction lanes

Lanes assign file ownership; they do not waive dependencies or imply that every lane can run at once. S-01 to S-08 establish the native fixture, signed per-user lifecycle, fixture-backed pairing boundary, read-only readiness, one-simulator admission, exact artifact admission unit partition execution against recorded invocations, and receipts with their evidence sent to a stand-in for the Studio; the other 5 of the first 13 slices remain planned. The complete seven-feature cut is in [ROADMAP-LINKS.md](ROADMAP-LINKS.md); F-04 carries two pieces of unsliced construction (binding the execution seam to the verifier's adapter and the paired route, under the D-05 ruling, and binding the receipt transport seam to a Core receipt contract and Control's endpoint) and all acceptance is pending. Existing slice IDs, briefs and observable completion criteria are unchanged.

Two first-link slices, S-14 and S-15, were added to W1 on 2026-12-08 under F-02 and are taken ahead of the other open slices. Both landed the same day. F-02 still has unsliced construction, named in ROADMAP-LINKS.md.

## Assignment and order

| Lane | Slices | Role | Eligible handoff |
|---|---|---|---|
| W0 | S-01, S-02, S-13 | Foundation, shared-file integration and final host rollout | S-01 after qualified core contracts; S-02 after S-01; S-13 only after every listed slice/paired prerequisite |
| W1 | S-03, S-04, S-05, S-06, S-07, S-08, S-09, S-10, S-14, S-15 | Pairing through safe execution, receipts and drain, and the link identity and named hello | S-03 after S-02; then the existing SLICES dependency chain, one slice at a time; S-07, S-08, S-15 and S-14 landed 2026-12-08; S-09 follows on that chain |
| W2 | S-11 | Simulator UI phase two | S-10 plus accepted real S-07 unit, accepted paired S-08 whole gate and proven claude-config UI adapter |
| W3 | S-12 | Native interface refinement and consolidated visual evidence | S-10 plus core S-07 presentation; freeze and ownership transfer from W1 before UI refinement |

One active worker per lane; each implementation item uses its own owned branch/worktree. The normal order is W0 foundation → W1 → W2/W3 → W0 rollout. W1 is serial because its dependencies and app/service wiring overlap. W0 does not execute S-13 early merely because its lane was used first. No worker is authorized to start another lane’s slice by this document.

## Exclusive path ownership

All paths are proposed until their slices create them. Read each slice’s **Owns** field as well as this table. A named file wins over a directory description. A file outside the claimed slice’s scope requires a handoff before editing.

| Owner | Paths and boundaries |
|---|---|
| W0 integration owner | `SignalboxWorker.xcodeproj/**`; app/helper signing, entitlements, LaunchAgent configuration and target membership; `Apps/Worker/` app entry/composition and `Services/WorkerService/` service entry/composition; `Resources/Localizable.xcstrings` and any shared string catalogue; `test/run.sh`; `tools/run-worker.sh`; `tools/export-worker-snapshots.sh`; shared fixture clock/root/process/transport/executor seams and fixture transcript; dependency pins; common test support and snapshot fixture registry |
| W0 foundation / rollout | `Services/WorkerService/FixtureSession.swift`, `ServiceLifecycle.swift`; `Apps/Worker/ServiceConnection.swift`; `Tests/WorkerTests/FixtureSessionTests.swift`, `ServiceLifecycleTests.swift`, `RolloutTests.swift`; final `docs/INSTALLATION.md`, `docs/ACCEPTANCE.md`, `docs/REVIEW.md` integration |
| W1 until S-10 handoff | `PairingStore.swift`, `ControllerConnection.swift`, `LinkIdentity.swift`, `PairingFixture.swift`, `ReadinessCollector.swift`, `HeartbeatPublisher.swift`, `AdmissionCoordinator.swift`, `AdmissionFixture.swift`, `LeaseAdapter.swift`, `ArtifactReceiver.swift`, `ArtifactCache.swift`, `ArtifactFixture.swift`, `PartitionExecutor.swift`, `OwnedProcessRunner.swift`, `ExecutionFixture.swift`, `ResultCollector.swift`, `ReceiptUploader.swift`, `AuthoritySupervisor.swift`, `RecoveryJournal.swift`, `DrainController.swift` under `Services/WorkerService/`; `Apps/Worker/PairingView.swift`, `ReadinessView.swift`, `AdmissionView.swift`, `ArtifactView.swift`, `AttemptDetailView.swift`, `WorkerControls.swift`; their named S-03–S-10 test files and `LinkIdentityTests.swift` in `Tests/WorkerTests/` |
| W2 | `Services/WorkerService/SimulatorUIExecutor.swift`; `Tests/WorkerTests/SimulatorUIAdmissionTests.swift`. Frozen executor/admission/service wiring may be changed only by W0 integration after a reviewed handoff. |
| W3 after S-10 handoff | Native layout/accessibility refinements in `Apps/Worker/` excluding the frozen entry/composition; `Tests/WorkerAppTests/InterfaceStateTests.swift`; slice-specific native capture output and review notes. W1’s named view files transfer to W3 only after S-10 lands. Shared catalogues, exporter and snapshot registry remain W0-owned. |

W1 may change its own leaf files and named tests in sequence. Its broad `Apps/Worker/` references do not convey ownership of app entry points or project configuration. S-12’s broad UI/refinement ownership does not convey ownership of the service executor, shared catalogue, project or entry points. W0 integrates changes to those files; this clarifies existing scope without changing a brief.

## Shared-file handoff and conditional overlap

S-02’s landed receipt records the immutable foundation commit; docs/NATIVE-FOUNDATION.md records the actual app/service entry paths, catalogue paths, fixture/test support files and dependency revisions. Freeze those common files before W1 starts. W1 supplies any necessary entry/project/catalogue/test-seam change as an explicit integration request: base commit, exact path, required behaviour, symbols/string keys/target entries and scoped verification. W0 applies it serially in an integration window while the requesting lane stops editing the affected candidate, then hands back the landed revision. Integrate within the requesting slice before it can be complete; do not create placeholder APIs or defer tests.

At S-10 completion, W1 freezes service admission/execution/receipt interfaces and transfers its named native views to W3. Record the immutable base, exact allowed W2/W3 paths, acceptance evidence that makes S-11 eligible and who holds W0 integration ownership. Only then may W2 and W3 overlap on disjoint leaf files. They submit catalogue additions, project membership, common fixtures/exporter changes and shared documentation as W0 integration requests rather than editing them concurrently. If either needs an interface change, pause overlap and complete that handoff before resuming. If the native framework/project requires broad common-file edits or disjoint ownership cannot be demonstrated, run S-11 then S-12 serially.

W2 owns UI execution evidence for its slice; W3 owns native capture/review evidence for its slice. Keep each slice’s evidence in a separate BuildDrive evidence folder while overlap is active. W0 alone integrates shared `docs/INSTALLATION.md`, `docs/ACCEPTANCE.md` and `docs/REVIEW.md` changes from those evidence handoffs. Each slice worker must update its own completion row and the complete affected feature mappings/progress in `SLICES.md`, `ROADMAP.md` and `ROADMAP-LINKS.md` on its owned branch, reconciling completion in the same item commit. This narrow tracking exception conveys no source-file ownership. Serialize tracker landing/reconciliation with W0, preserve both slices on rebase and re-run the canonical checker; never change another slice’s record or acceptance without its evidence. Acceptance-document edits remain serial integration handoffs. A W0 integration window is not simultaneous W0 rollout and introduces no independent roadmap slice.

## Cross-repository gates

Qualified `signalbox-core:S-01` through S-07 prerequisites and the semantic Control/claude-config boundaries remain those in [integration ownership](docs/INTEGRATION.md#dependency-order). Pin exact committed contracts before implementation. Local skeletons can use deterministic fake controllers; real mutual TLS, artifacts, unit and whole-gate acceptance require the corresponding landed Control/adapter endpoints. Core aggregate consumer acceptance is not a bootstrap dependency.

S-11 remains blocked by real-unit and paired whole-gate acceptance even when W2 is idle. W3 may prepare evidence while that host acceptance is pending, without claiming simulator UI readiness or Greg’s approval. S-13 waits for both lanes and each explicit real-host/human requirement. No app build, installation or runtime acceptance has been verified by assigning these lanes.
