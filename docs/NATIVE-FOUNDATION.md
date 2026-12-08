# Worker native fixture foundation

The Worker can show supplied work in a native menu without admitting or executing it.

## Build and test

`./test/run.sh --arena "$HOME/DerivedData/adhoc/signalbox-worker-s01"` invokes the canonical native verifier. It builds the actual app and runs app-hosted Swift Testing, including native renders and compiled translations. The scheme lists its test target directly; there is no separate test plan, package-only suite or pointer-driving UI target.

Core is a remote Swift package pinned to `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` in the Xcode project and resolved package record. `Dependencies.json` records the same identity. No sibling checkout or copied wire models are used. The initial deployment target is macOS 14, matching Core. The local development bundle identifier is `com.signalbox.worker`; the app and tests inherit the established local Control development team. This is neither a service install nor signed two-host rollout acceptance.

## Launch and export

`./tools/run-worker.sh --fixture active` builds then launches the native menu bar app. Click its question-mark menu icon to see the fixture. Its execution controls remain absent: a fixture grants no authority, service permission, pairing, admission or simulator claim. Closing/quitting this skeleton does not promise a persistent service; S-02 supplies that lifecycle.

To use an already built arena:

```sh
./tools/run-worker.sh --built --fixture active --capture "$HOME/BuildDrive/evidence/worker-active.png" --state "$HOME/BuildDrive/evidence/worker-active.json"
./tools/export-worker-snapshots.sh "$HOME/BuildDrive/evidence/worker-fixtures-new"
```

Use a new output path. Capture refuses existing output. The exporter builds once and exports active/idle/unknown/long-title in light/dark. `SIGNALBOX_WORKER_ARENA` selects the owned arena. `--language en|es|de|fr|ja` and `--appearance light|dark` are explicit, deterministic preview inputs. Supplied work titles stay verbatim. Unknown options and unsupported values fail with exit 2. Export failure exits 1.

Capture uses ImageRenderer on the same `WorkerMenu` SwiftUI composition as the actual menu. It renders headlessly without pointer automation, another application’s windows or a simulator. The shell opens the output descriptors; the app does not need evidence-directory access. Capture profiles go to `/dev/null`; verification coverage remains separate. The structured record contains the original Core presentation transcript, original full accessible titles, fixture label, language, independent unpaired state and disabled execution. PNGs show a visible localized fixture label. Unknown observation never becomes healthy idle. Fixture contact and occupancy stay unknown even when its sample job stage says testing.

## Permanent seams

`FixtureSession` consumes Core’s injected clock, roots, process identity, fixture reader, transport and artifact executor. A separate process inspector defaults to refusal. Replay reads only its supplied fixture through the reader and clock; it never invokes process, transport, executor or roots. All preview paths use fixture-only roots and effects that throw if called. Core owns every wire/projection model. `WorkerState` and `WorkerJob` are display-only records, not service messages.

W0 owns `WorkerApp.swift`, `WorkerMenu.swift`, `FixtureSession.swift`, project/pins/catalogue/fixtures, tests and launcher composition. No entry point is frozen for W1 until the S-02 lifecycle handoff. Later workers preserve these permanent fixture seams. Real service registration, pairing/readiness, execution, native product review and host acceptance remain in their own slices.

## Construction evidence and package ownership

S-01’s full canonical native gate passed on 2026-12-06 with seven app-hosted Swift Testing tests, the shipping app build and five-locale translations. New app/service source coverage is 214/224 executable lines (95.54%); the pre-slice repository had no executable source/harness, so no measured before percentage or improvement is claimed. Twelve fresh PNG/state pairs were exported with the documented built launcher and inspected. The durable receipt records exact commits, logs and landing proof: `/Users/greg/BuildDrive/runs/signalbox-work-project-20261206/signalbox-worker-S-01-resume1-receipt.md`.

The app owns the Core package dependency. Its hosted test target depends on that app and imports the available Core module through the host build; do not add a second package product link to the test target. A duplicate link made XCTest load the separate linker-signed `PackageFrameworks` wrapper before main instead of the app’s valid team-signed embedded copy. Removing the duplicate link let the same arena run all seven native tests. Signing, hardened runtime and permission settings were preserved; no alert was accepted by automation. Native fixture evidence remains separate from service, pairing, remote execution, real-host lifecycle and Greg’s visual approval.

## S-02 lifecycle foundation and W0 handoff

The shipping app entry remains `Apps/Worker/WorkerApp.swift`. Default launch now shows the service menu from `Apps/Worker/ServiceConnection.swift`; explicit fixture/capture arguments retain S-01's side-effect-free composition. `WorkerServiceMenu` displays local registration/session, Unpaired and Execution disabled. It never declares execution readiness. `SystemServiceRegistration` is the SMAppService adapter; `ServiceRegistering` and `ServiceTransport` remain permanent injected seams.

`Services/WorkerService/ServiceLifecycle.swift` is compiled into the app and bundled `SignalboxWorkerService` target. Its conditional helper entry owns one `ServiceSupervisor`, `WorkerServiceListener` and per-user Mach service. The local `ServiceSessionSnapshot` contains only session/process/work-presence information, not duplicated Core wire contracts. `setActiveWork` is the atomic future integration seam; it refuses new work once an idle stop begins. No work-admission, pairing, lease, network or drain policy exists in this foundation. RPC exposes only snapshot and idle-stop, never arbitrary work injection.

W0 freezes these common files for W1: both app entry/composition files, lifecycle/service entry, `FixtureSession.swift`, `WorkerMenu.swift`, `SignalboxWorker.xcodeproj/**`, `Resources/Localizable.xcstrings`, `Resources/com.signalbox.worker.service.plist`, S-01 fixture resources, `Tests/WorkerTests/FixtureSessionTests.swift`, `ServiceLifecycleTests.swift`, launcher/harness scripts, and the exact package pins. W1 supplies any changes to them as the explicit integration request specified in LANES.md. Its S-03 leaf pairing files may consume the existing supervisor seam but cannot replace or silently modify shared composition. W0 integrates such changes serially within that owning item. This handoff grants no concurrent edits or runtime acceptance.

Signing remains team `9372WR2F3F`, app `com.signalbox.worker`, helper `com.signalbox.worker.service`, hardened runtime enabled. The Core dependency remains the exact revision above; service implementation has no second package link or source checkout. Installation and actual client-process reconnect/stop procedures are in [INSTALLATION.md](INSTALLATION.md). Separate native/host/lifecycle/visual acceptance remains pending as recorded there; this is a foundation freeze, not rollout approval.

## S-03 serial W0 integration

Parent delegated the sole S-03 worker both W1 leaf ownership and the serial W0 window at immutable base `1b360597d39299f1bc3dd4b69bf38dcd88f350a5`. The integrated paths are app/helper Core source/product membership, authenticated `WorkerServiceRPC.pairing(action:payload:reply:)`, supervisor forwarding to the service-owned `PairingService`, client/menu pairing composition, shared string catalogue, and the explicit pairing fixture export registry. Signing, team, entitlements, LaunchAgent identity and exact Core pin are unchanged. Test-only TLS resources belong only to the hosted test bundle, with no duplicate direct Core test link. Source/behaviour boundaries and acceptance limits are documented in INSTALLATION.md.

S-03 construction verification passed the final canonical full app/helper gate with 30 actual Swift Testing tests, five-locale translation checks and exit 0. Scoped pairing ran 14 tests; the renderer integration check ran 9 lifecycle tests. Final app-source coverage is 1018/1170 (87.01%), compared with measured S-02 428/524 (81.68%) after deduplicating the lifecycle source compiled by app and helper. New pairing sources all have executed coverage. Ten final labelled native captures were exported and inspected, with corrected selected-state records verified separately. Real Control/Worker pairing, MacBook rollout and Greg visual acceptance remain pending. The permanent pairing fixture, exact TLS/approval exchange, manual-address setup and isolated public test identity are documented in INSTALLATION.md.

## S-04 candidate handoff — not landed

The sole S-04 worker received the serial W0 integration window at immutable base `e0847aa`. The concrete native readiness candidate and shared composition changes are documented in [READINESS.md](READINESS.md). The continuation rebases onto migration 08fa3b6, adopts exact Core 456a8f3 through GitHub and integrates the source-landed read-only producer a323e528. Structured report/context/full-response transport and supported runtime discovery now exist. D-04 (2026-12-08) moved the producer pin to claude-config 9ce89dc8; the default native export then read that producer, so S-04 is landed and F-02 construction is 2/2. No real-host acceptance is claimed. S-01 package linkage and the S-03 renderer are preserved.

## S-05 serial W0 integration

The sole S-05 worker held W1 leaf ownership and, with no other worker live in the repository, applied the W0 integration serially at immutable base `01efa0e6039bb08d7e7214aa8debb6b09b73031f`. The integrated shared paths are: the exact Core pin moved from `456a8f3` to `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (protocol 1.2 admission contract) in the project, resolved record and `Dependencies.json`; app/helper/test membership for the admission sources, view, fixtures and tests; the helper's control composition in `ServiceLifecycle.swift`, which now routes authenticated admission requests to one `AdmissionService`; the `--admission-fixture` export argument in `WorkerApp.swift`; nineteen catalogue keys in five locales; and the admission loop in `tools/export-worker-snapshots.sh`. `PairingStore` accepts `admissionRequest` in its control vocabulary and the advertised protocol is 1.2. Two pairing test doubles became internal so the admission suite reuses them. Signing, team, entitlements, LaunchAgent identity and the D-04 lease pin are unchanged; the hosted test target still has no direct Core link. Behaviour and limits are in [ADMISSION.md](ADMISSION.md); pending host checks are in [ACCEPTANCE.md](ACCEPTANCE.md).

## S-06 serial W0 integration

The sole S-06 worker held W1 leaf ownership and, with no other worker live in the repository, applied the W0 integration serially at immutable base `0943437c2decb210e30a34658f5c85244e236582`. The integrated shared paths are: app and helper membership for `ArtifactReceiver.swift` and `ArtifactCache.swift`; app-only membership for `ArtifactFixture.swift` and `ArtifactView.swift`; hosted test membership for `ArtifactAdmissionTests.swift`; the `--artifact-fixture` and `--artifact-scratch` export arguments in `WorkerApp.swift`; thirty-nine catalogue keys in five locales; and the artifact loop in `tools/export-worker-snapshots.sh`, which builds its throwaway caches under `SIGNALBOX_WORKER_SCRATCH` or `~/BuildDrive/scratch`. The helper's service composition is unchanged: nothing routes a controller frame to the receiver, because Core has no committed artifact offer or chunk contract. The Core pin, signing, team, entitlements, LaunchAgent identity and the D-04 lease pin are unchanged; the hosted test target still has no direct Core link. Behaviour and limits are in [ARTIFACTS.md](ARTIFACTS.md); pending host checks are in [ACCEPTANCE.md](ACCEPTANCE.md).
