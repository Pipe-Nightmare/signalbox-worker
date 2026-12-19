# Worker native fixture foundation

The Worker can show supplied work in a native menu without admitting or executing it.

## Build and test

`./test/run.sh --arena "$HOME/DerivedData/adhoc/signalbox-worker-s01"` invokes the canonical native verifier. It builds the actual app and runs app-hosted Swift Testing, including native renders and compiled translations. The scheme lists its test target directly; there is no separate test plan, package-only suite or pointer-driving UI target.

Core is a remote Swift package pinned to `dd4ced11a856fa1006ea369d25df73e346be1bed` in the Xcode project and resolved package record (B-24: Core B-04, the `attemptRefused` report a Worker sends for an ordered attempt that ended before any test; on Core B-03's 4 MiB + 64 KiB frame that carries a whole manifest). `Dependencies.json` records the same identity. No sibling checkout or copied wire models are used. The initial deployment target is macOS 14, matching Core. The local development bundle identifier is `com.signalbox.worker`; the app and tests inherit the established local Control development team. This is neither a service install nor signed two-host rollout acceptance.

## Launch and export

`./tools/run-worker.sh --fixture active` builds then launches the native menu bar app. Click its unavailable menu icon to see the fixture. Its execution controls remain absent: a fixture grants no authority, service permission, pairing, admission or simulator claim. Closing/quitting this skeleton does not promise a persistent service; S-02 supplies that lifecycle.

To use an already built arena:

```sh
./tools/run-worker.sh --built --fixture active --capture "$HOME/BuildDrive/evidence/worker-active.png" --state "$HOME/BuildDrive/evidence/worker-active.json"
./tools/export-worker-snapshots.sh "$HOME/BuildDrive/evidence/worker-fixtures-new"
```

Use a new output path. Capture refuses existing output. The exporter builds once (or not at all with `--built`) and exports every state in the app's review plan in light and dark, then in the other four languages, with an index; see [the first-look review](REVIEW.md). `SIGNALBOX_WORKER_ARENA` selects the owned arena. `--language en|es|de|fr|ja` and `--appearance light|dark` are explicit, deterministic preview inputs. Supplied work titles stay verbatim. Unknown options and unsupported values fail with exit 2. Export failure exits 1.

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

## S-07 serial W0 integration

The sole S-07 source worker held W1 leaf ownership and, with no other source worker live in the repository, applied the W0 integration serially at immutable base `fd338bafc62f6ac66c02e3228d850005ed185e74`. The integrated shared paths are: app and helper membership for `PartitionExecutor.swift` and `OwnedProcessRunner.swift`; app-only membership for `ExecutionFixture.swift` and `AttemptDetailView.swift`; hosted test membership for `UnitExecutionTests.swift`; the `--execution-fixture` and `--execution-scratch` export arguments in `WorkerApp.swift`; thirty-four catalogue keys in five locales; and the execution loop in `tools/export-worker-snapshots.sh`, which replays beneath the same scratch directory as the artifact loop. `AdmissionCoordinator.swift` gained `claim` and `finish` for the execution owner; `ArtifactFixture.swift` can build a package for a named partition. The helper's service composition is unchanged: nothing constructs a `PartitionExecutor`, the control vocabulary still refuses `executePartition`, and no package dependency was added, because the verifier's execution adapter is a private library this public project cannot yet depend on (DECISIONS.md D-05). The Core pin, signing, team, entitlements, LaunchAgent identity and the D-04 lease pin are unchanged; the hosted test target still has no direct Core link. Behaviour and limits are in [EXECUTION.md](EXECUTION.md); pending host checks are in [ACCEPTANCE.md](ACCEPTANCE.md).

## S-08 serial W0 integration

The sole S-08 source worker held W1 leaf ownership and, with no other source worker live in the repository, applied the W0 integration serially at immutable base `8a8d55306d478971da3098cf90eba1c689f93540`. The integrated shared paths are: app and helper membership for `ResultCollector.swift` and `ReceiptUploader.swift`; hosted test membership for `ReceiptTests.swift`; the `--receipt-fixture` and `--receipt-scratch` export arguments in `WorkerApp.swift`; twenty-eight catalogue keys in five locales, four of them counts with plural forms, the catalogue's first; and the receipt loop in `tools/export-worker-snapshots.sh`, which replays beneath the same scratch directory as the execution loop. `ExecutionFixture.swift` gained the stand-in Studio and the receipt replays and stays app-only; `AttemptDetailView.swift` shows a receipt when it is given one. The helper's service composition is unchanged: nothing constructs a `ResultCollector` or a `ReceiptUploader`, the control vocabulary is as it was, and no package dependency was added, because Core has no operation that carries a receipt. The Core pin, signing, team, entitlements, LaunchAgent identity and the D-04 lease pin are unchanged; the hosted test target still has no direct Core link. Behaviour and limits are in [EVIDENCE.md](EVIDENCE.md); pending host checks are in [ACCEPTANCE.md](ACCEPTANCE.md).

## S-15 serial W0 integration

The sole S-15 worker held W1 leaf ownership and, with no other worker live in the repository, applied the W0 integration serially at immutable base `72867f2565d6a9e6793508fa7777d954bc852a4e`. The integrated shared paths are: a new app resource, `Resources/InfoPlist.xcstrings`, holding the local-network reason in five locales, with its app membership in the project; `INFOPLIST_KEY_NSLocalNetworkUsageDescription` on the app and on the helper, whose Info.plist is embedded in its binary; one catalogue key in five locales; and the pairing branch of the export in `WorkerApp.swift`, which now asks `PairingFixture.record(mode:)` for the whole record instead of assembling it. No target membership, signing, entitlement, pin or launcher changed. `PairingStore.swift` gained one optional snapshot field, `workerName`; `ControllerConnection` and `PairingService` now require the Worker's identity when built, so nothing can dial under a default one. The identity comes from `ReadinessService.workerIdentity(defaults:)`, the injected preferences seam: tests and fixtures pass `MemoryIdentityDefaults`, production passes the service's own preferences. No real host showed the name or the local-network dialog; both are pending in [acceptance](ACCEPTANCE.md).

## S-14 serial W0 integration

The sole S-14 worker held W1 leaf ownership and, with no other worker live in the repository, applied the W0 integration serially at immutable base `e6d0da1a5b84dd9c198e48d8cbc89afa2123a662`. The integrated shared paths are: app and helper membership for the new `Services/WorkerService/LinkIdentity.swift` and test membership for `Tests/WorkerTests/LinkIdentityTests.swift`; five catalogue keys in five locales; and one more action, `createIdentity`, on the existing authenticated `WorkerServiceRPC.pairing(action:payload:)` call, so the XPC interface itself is unchanged. No signing, entitlement, pin, launcher or Info.plist changed. `PairingStore.swift` gained one optional snapshot field, `identityFingerprint`; `PairingService` now requires a `LinkIdentity` when built, and `NativeControllerDialer.identity(label:in:)` takes an optional keychain so a check can stay out of the user's own. The Keychain is behind the `LinkIdentityKeychain` seam: production passes `SystemLinkIdentityKeychain`, tests and the fixture export pass `MemoryLinkIdentityKeychain`, which lives in the fixture file and is not compiled into the helper. No real host has made an identity; that is pending in [acceptance](ACCEPTANCE.md).

## S-09 serial W0 integration

The sole S-09 source worker held W1 leaf ownership and, with no other source worker live in the repository, applied the W0 integration serially at immutable base `78bd2412727545c110fd7fc9064f782005c0f97b`. The integrated shared paths are: app and helper membership for `AuthoritySupervisor.swift` and `RecoveryJournal.swift`; hosted test membership for `RecoveryTests.swift`; the `--recovery-fixture` and `--recovery-scratch` export arguments in `WorkerApp.swift`; twenty-eight catalogue keys in five locales, two of them counts with plural forms; and the recovery loop in `tools/export-worker-snapshots.sh`, which replays beneath the same scratch directory as the receipt loop. `ExecutionFixture.swift` gained the recovery replays, a stand-in for this Mac's processes, a lease backend that still holds an earlier run's reservation and a bench that can stand for a restarted service, and stays app-only; its recorded runner now does what the adapter does when authority is lost mid-run, which changed two S-07 expectations. `PartitionExecutor.swift` asks the supervisor for attempt authority and gained `reconcile`; `ReceiptUploader.swift` takes an optional ledger; `OwnedProcessRunner.swift` gained `OwnedProcessInspector`; `AttemptDetailView.swift` gained the fence lines and `RecoveryView`. The helper's service composition is unchanged: nothing constructs a supervisor, a journal or an executor, no journal location is chosen, and no signing, entitlement, pin, launcher or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`. See [recovery](RECOVERY.md).

## S-10 serial W0 integration

The sole S-10 source worker held W1 leaf ownership and, with no other source worker live in the repository, applied the W0 integration serially at immutable base `be82ed75345449b8806de85a63bc8131cd55b3a7`. The integrated shared paths are: app and helper membership for `DrainController.swift`; app membership for `DrainFixture.swift` and `WorkerControls.swift`; hosted test membership for `DrainTests.swift`; the `--drain-fixture` and `--drain-scratch` export arguments in `WorkerApp.swift`; thirty-nine catalogue keys in five locales; and the drain loop in `tools/export-worker-snapshots.sh`, which replays beneath the same scratch directory as the receipt and recovery loops. `ServiceLifecycle.swift` gained `ServiceSupervisor.stopDrained`, the same atomic stop the menu's idle stop takes, for a caller with no reply to send; `stopIfIdle` behaves as before. `AuthoritySupervisor.swift` gained `setAdmission`, `admissionRecorded` and a reason on `invalidate`; `RecoveryJournal.swift` gained one optional record field, `admission`, and one fence reason, so a journal written before reads unchanged; `AdmissionCoordinator.swift` gained `withdraw`; `ReadinessCollector.swift` and `HeartbeatPublisher.swift` take the admission mode and report it as a blocker, defaulting to taking work; `PartitionExecutor.swift` gained one refusal label. `ExecutionFixture.swift` gained a lease backend that queues and cancels, a bench that holds the real `ServiceSupervisor` with a count where the service would exit and the real `DrainController`, and stays app-only. The helper's service composition is unchanged: nothing constructs a drain controller, a supervisor, a journal or an executor, the XPC interface has no new call, the installed menu is unchanged, and no signing, entitlement, pin, launcher or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`. See [pause, drain and stop](DRAIN.md).

## S-12 serial W0 integration

The sole S-12 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `3944c41f605453183273be04d6579c61e2cea2d7`. The integrated shared paths are: app membership for the new `Apps/Worker/InterfaceReview.swift` and hosted test membership for `Tests/WorkerAppTests/InterfaceStateTests.swift`, a new directory in the existing test target; the `--controls-fixture`, `--controls-scratch`, `--service-fixture` and `--review-plan tsv` arguments in `WorkerApp.swift`, with `exportAll()`, the export that can wait for the real menu's connection; `tools/export-worker-snapshots.sh`, rewritten to draw whatever the app's review plan names and to write an index, with `--built` to skip the build; `WorkerMenu.swift`, whose fixture capture now goes through the shared hosted render and which gained `View.spoken`; one heading trait and one caption in `ServiceConnection.swift`'s menu; `DrainFixture.run`, which takes an optional observer of each step; and `ReadinessFixture.publication`. `NativePairingCapture.inspector` is a review seam on the shared render: nothing in the app sets it, and a test uses it to read the view that is about to be drawn. No string catalogue key, signing, entitlement, pin, launcher wrapper or Info.plist changed, the helper's service composition is unchanged, and the Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`. See [the first-look review](REVIEW.md).

## F-04 adapter binding, serial W0 integration

The sole worker of the adapter binding (D-05, no slice) applied the W0 integration serially at immutable base `4ad7490ad1a6a5a0c91e9c0f0912db0c3d03f856`, with no other worker live in the repository. The integrated shared paths are: app and helper membership for the new `Services/WorkerService/UnitExecutorChild.swift`; hosted test membership for `Tests/WorkerTests/UnitExecutorChildTests.swift`; the three recorded dialogues in `Resources/UnitExecutorFixtures/` as resources of the test bundle only, never of the app or the helper; and one catalogue key, "Execution adapter unavailable", in five locales. `PartitionExecutor.swift` gained the `adapterUnavailable` refusal and the owner's own record of whether the adapter asked anything. A second pin joins the lease script's: `claude-config` `scripts/worker-unit-executor.py` at `35f204344d50ea6f942666a16c09ed023ef80b0e`, SHA-256 `705760af70c66efbd45c30e04baaf2b68d05f6b4e813ea121300d1cdf87169a2`. No signing, entitlement, launcher wrapper, export argument or Info.plist changed, the helper's service composition is unchanged, nothing constructs the child, and the Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`. See [unit execution](EXECUTION.md).

## S-16 serial W0 integration

The sole S-16 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `69e633a5fe8a808ffbef75a0d5ced9c3c4f6fceb`, as the S-16 palette record in [LANES.md](../LANES.md) allows. The palette is `signalbox-control` S-26 at `0b6130076e9199a1a07bf8b28080a673e00c2293`: its eleven roles (`surface`, `hairline`, `text`, `secondaryText`, `held`, `heldText`, `freeOutline`, `unconfirmed`, `waste`, `attention`, `stale`), set names and dark and light sRGB values, copied into this repository's own `Resources/Assets.xcassets/Palette*.colorset`, with the recorded copy in `Resources/Palette/studio-palette.json`, a resource of the test bundle only. No code is shared. The integrated shared paths are: app membership for the new `Apps/Worker/Palette.swift`, hosted test membership for `Tests/WorkerAppTests/PaletteTests.swift` and test-bundle membership for the record in `SignalboxWorker.xcodeproj/project.pbxproj`; the menu scene in `Apps/Worker/WorkerApp.swift`, whose menu, divider and Quit row are now one written-out stack on the surface; `Apps/Worker/WorkerMenu.swift`; `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`; the two capture wrappers in `Apps/Worker/InterfaceReview.swift`; and `docs/REVIEW.md`. In the ten view files every window-background fill became the surface role with the text role as the default foreground, every secondary foreground the `secondaryText` role and every divider a `Hairline`. No string catalogue key, exporter, review-plan entry, signing, entitlement, pin, launcher wrapper or Info.plist changed, no `AccentColor` set was added, the helper's service composition is unchanged, and the Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-17 serial W0 integration

The sole S-17 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `af7a123f61e6caa78465f0a050f5e1a0f8080195`, as the S-17 line of the S-16 palette record in [LANES.md](../LANES.md) allows. It consumes the eleven roles S-16 copied from `signalbox-control` S-26 at `0b6130076e9199a1a07bf8b28080a673e00c2293`, unchanged, and maps the simulator place as the Studio's `ResourceRows.role` maps a lease: `occupied` held, `available` free outline, `unknown` and `conflicting` unconfirmed. The integrated shared paths are two: the `Occupancy unknown` line of `Apps/Worker/WorkerMenu.swift`, now a `PlaceLabel` edged in unconfirmed, and `docs/REVIEW.md`. Its other paths are W3's: `Apps/Worker/Palette.swift` (the role mappings and `PlaceLabel`), `Apps/Worker/ReadinessView.swift`, `Apps/Worker/AdmissionView.swift`, `Tests/WorkerAppTests/PaletteTests.swift` and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No Swift file was added, so the project file is unchanged, and no string catalogue key, exporter, review-plan entry, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-18 serial W0 integration

The sole S-18 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `c9c9972ab2045695f4984fecbb44987193afb38b`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: app membership for the new `Apps/Worker/MenuStatus.swift` and hosted test membership for the new `Tests/WorkerAppTests/MenuStatusTests.swift` in `SignalboxWorker.xcodeproj/project.pbxproj`; seven catalogue keys in five locales in `Resources/Localizable.xcstrings` ("Service problem", "Setup", "Out of contact", "Working", "Can't take work", "Eligible", "Unconfirmed"); `WorkerServiceMenu`'s header in `Apps/Worker/ServiceConnection.swift`, where the app's name and the line `Service connected` give way to this Mac's name and its status, with `Execution disabled` moved under them; `ServiceMenuFixture` in `Apps/Worker/InterfaceReview.swift`, which gains `connected-no-identity`, the menu's status in its record and one `InterfaceReview.states` entry; and `docs/REVIEW.md`. Its other paths are W3's: `Apps/Worker/PairingView.swift` (the name line and the identity sentence removed from the panel, whose capture draws the name above it), `Apps/Worker/Palette.swift` (`Palette.status`) and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No catalogue key was removed, `ServiceConnection.label` keeps its words, and no exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-19 serial W0 integration

The sole S-19 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `2af058feb51d73920b800bd6057803b403830cf5`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: app membership for the new `Apps/Worker/SetupSteps.swift` and hosted test membership for the new `Tests/WorkerAppTests/SetupStepsTests.swift` in `SignalboxWorker.xcodeproj/project.pbxproj`; six catalogue keys in five locales in `Resources/Localizable.xcstrings` ("Install the service", "Pair with the Studio", "Open Login Items", "Done", "Current step", "Later step"); `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`, where the registration line, the Install service button and the Unpaired line give way to the three setup steps wherever there are steps, and a step's button calls the menu's existing actions or `SMAppService.openSystemSettingsLoginItems()`; `ServiceMenuFixture` in `Apps/Worker/InterfaceReview.swift`, which gains `connected-unpaired` and one `InterfaceReview.states` entry; and `docs/REVIEW.md`. Its other paths are W3's: `Apps/Worker/PairingView.swift` (inside step 3 it omits the status its title says and draws its button as the step's prominent control), `Apps/Worker/MenuStatus.swift` (a service still to install or allow is Setup), `Tests/WorkerAppTests/MenuStatusTests.swift` and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No catalogue key was removed, `ServiceConnection.label` keeps its words, no service operation was added, and no exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-20 serial W0 integration

The sole S-20 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `859d9eed53609129f8d1358a979fc8d022e67b05`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: app membership for the new `Apps/Worker/SimulatorPlaceView.swift` and hosted test membership for the new `Tests/WorkerAppTests/SimulatorPlaceTests.swift` in `SignalboxWorker.xcodeproj/project.pbxproj`; four catalogue keys in five locales in `Resources/Localizable.xcstrings` ("Simulator", "Held", "Free", "Last known"); `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`, which draws a paired Mac's one simulator place under the status and asks its readiness panel not to repeat occupancy or the last-known work; `ServiceMenuFixture` and `PreviewServiceTransport` in `Apps/Worker/InterfaceReview.swift`, where the stand-in service answers with the readiness it is given and the fixtures gain `connected-busy` and `connected-lease-unknown` with one `InterfaceReview.states` entry each; and `docs/REVIEW.md`. Its other paths are W3's: `Apps/Worker/Palette.swift` (the place's ground, its hatch and the colours inside it), `Apps/Worker/ReadinessView.swift` (`showsPlace`, true everywhere but the real menu) and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No catalogue key was removed, `ServiceConnection.label` keeps its words, no service operation was added, and no exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-21 serial W0 integration

The sole S-21 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `0232ed3b3040c47ab4a83c6db2e75fe32ba1d3db`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: app membership for the new `Apps/Worker/BlockerAdvice.swift` and hosted test membership for the new `Tests/WorkerAppTests/BlockerAdviceTests.swift` in `SignalboxWorker.xcodeproj/project.pbxproj`; twenty-one catalogue keys in five locales in `Resources/Localizable.xcstrings` (eighteen remedy sentences, "Expanded", "Collapsed" and the count "%lld issues" with its plural forms); `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`, which gains `blockersExpanded` (false) and passes it to its readiness panel; `ServiceMenuFixture` and `NativeServiceMenuCapture` in `Apps/Worker/InterfaceReview.swift`, where the fixtures gain `connected-blocked` with one `InterfaceReview.states` entry, `drawnOpen` names the one fixture a capture draws open, and the capture takes `blockersExpanded`; one line in `Apps/Worker/WorkerApp.swift`, where the service export passes `ServiceMenuFixture.drawnOpen` to that capture; and `docs/REVIEW.md`. Its other paths are W3's: `Apps/Worker/ReadinessView.swift` (`BlockerList`, `blockersExpanded`, readiness pictures drawn open) and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No catalogue key was removed (`New work blocked` is no longer drawn but stays in the catalogue), blocker labels in `ReadinessCollector.swift` are unchanged, `ServiceConnection.label` keeps its words, no service operation was added, and no exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-22 serial W0 integration

The sole S-22 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `a9168d28318f678816ce6ae75409fb24121f7e27`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: app membership for the new `Apps/Worker/WorkerSettingsView.swift` and hosted test membership for the new `Tests/WorkerAppTests/SettingsTests.swift` in `SignalboxWorker.xcodeproj/project.pbxproj`; six catalogue keys in five locales in `Resources/Localizable.xcstrings` ("Pairing", "Service", "Work", "This Mac", "Copy" and "Settings…"); `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`, which no longer draws the service session or Stop idle service, draws its pairing and readiness panels without their details, and draws a Settings… button after Refresh service; `ReviewKind`, `InterfaceReview.states` and the new `SettingsFixture` in `Apps/Worker/InterfaceReview.swift`, where a `settings` review kind (`--settings-fixture`) names three fixtures, each with one state, over the real menu's own stand-in connections; `Apps/Worker/WorkerApp.swift`, which gains the `Settings` scene, the `--settings-fixture` option and its export through `exportAll`; and `docs/REVIEW.md`. Its other paths are W3's: `Apps/Worker/PairingView.swift` and `Apps/Worker/ReadinessView.swift` (each gains `showsDetails`, false in the real menu; the readiness panel's facts are drawn by the new `MacFactsView` and its battery switch is removed) and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No catalogue key was removed, `ServiceConnection` and its requests are unchanged, no service operation was added, and no exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-23 serial W0 integration

The sole S-23 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `997d281366eda53bd1f0db6441af3868796be97d`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: `Resources/Localizable.xcstrings`, which gains the one plural key "Last heard %lld s ago" in five locales and loses the six keys only the old contact lines used ("Observation age", "seconds ago", "Last controller contact", "Controller contact current", "Contact stale" and "Contact unavailable"); `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`, which passes a current contact's age to the status header as help; `ServiceMenuFixture` and `InterfaceReview.states` in `Apps/Worker/InterfaceReview.swift`, which gain the `connected-stale` fixture and its one state, and reword the two stale readiness states; and `docs/REVIEW.md`. It changed one frozen W1 test, `Tests/WorkerTests/ReadinessTests.swift`, in its label list only, as the record allows. Its other paths are W3's: `Apps/Worker/ReadinessView.swift` (the contact lines), `Apps/Worker/MenuStatus.swift` (the header's help), `Apps/Worker/Palette.swift` (the contact role's comment only) and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No Swift file was added, so the project file is unchanged; no thresholds, contact measurement, service operation, exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.

## S-24 serial W0 integration

The sole S-24 worker held W3 ownership of the native views and, with no other worker live in the repository, applied the W0 integration serially at immutable base `e55bede7e19c940714c808e1015a6464440f1cd1`, as the menu hierarchy record in [LANES.md](../LANES.md) allows. The integrated shared paths are: `Resources/Localizable.xcstrings`, which gains "Quit menu", "Not paired" and "Closes only this menu. The service keeps running." in five locales and loses "Quit", which nothing uses any more ("Refresh service" and "Quitting closes only this menu" stay, because the frozen `ServiceLifecycleTests` names them); `Apps/Worker/WorkerApp.swift`, whose menu scene no longer adds its own divider and Quit row under the menu, and whose `--service capture` path draws at the menu's width; `Apps/Worker/WorkerMenu.swift`, which holds the shared `MenuFooter` and its 290-point width, draws the fixture menu at it with the footer, and drops the header's Unpaired label; `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`, now 290 points wide and ending in the footer, without Refresh service, the Quitting caption, the paired branch's status line or the Unpaired line; `NativeServiceMenuCapture` in `Apps/Worker/InterfaceReview.swift`, which draws at the menu's width; `docs/REVIEW.md`; and one W0 test, `Tests/WorkerTests/FixtureSessionTests.swift`, whose long-title fixture menu is now expected at 580 pixels, the menu's width, in place of 880. Its other paths are W3's: `Apps/Worker/PairingView.swift` (`NativePairingCapture.render` takes a width, 440 by default, and the address prompt wraps), `Apps/Worker/MenuStatus.swift` (the header's row or stack), `Apps/Worker/ReadinessView.swift` (two lines wrap to their height) and `Tests/WorkerAppTests/InterfaceStateTests.swift`. No Swift file was added, so the project file is unchanged; no fixture, review-plan entry, exporter, service operation, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed. The Core pin stays `d56f1ca8e8930656581c3bac222c9e1b3608d4fd`.
## B-10 serial W0 integration
The sole B-10 worker, an unattended run with no other worker live in the repository, applied the W0 integration serially at immutable base `44985367687d5e6b779a1fe2b83a84f68cf014a1`, as LANES.md allows. The one integrated shared path is `Resources/Localizable.xcstrings`, which gains the label-and-value template "%1$@: %2$@" in five locales (French "%1$@ : %2$@", Japanese "%1$@：%2$@"; see D-08). Its other paths are the views' own: `Apps/Worker/AdmissionView.swift`, `Apps/Worker/ArtifactView.swift`, `Apps/Worker/AttemptDetailView.swift` (which also holds `WorkerStrings.labelled`, as an extension, so `WorkerMenu.swift` is untouched) and `Apps/Worker/WorkerSettingsView.swift`, with `Tests/WorkerAppTests/InterfaceStateTests.swift`. No catalogue key was removed, English text is unchanged, and no project membership, exporter, colour set, signing, entitlement, pin, launcher wrapper or Info.plist changed.

## S-25 — Menu bar status

W3 held exclusive W0 integration on `d283b2b07ab99756a029ba1af24b318ff737d407`.
The shared paths were `Apps/Worker/WorkerApp.swift` (label and refresh loop),
`Apps/Worker/ServiceConnection.swift` (remove the popover’s second poll),
`Apps/Worker/InterfaceReview.swift` (two labelled inputs and native captures),
`Resources/Localizable.xcstrings`, `SignalboxWorker.xcodeproj/project.pbxproj` (app membership),
this record and `docs/REVIEW.md`. The app polls its existing connection while the menu is closed.
The preview alone supplies an enabled input. Neither service authority nor dependency pins changed.

## Simulator place endpoints (S-26)

W3 held exclusive W0 integration on `a5916c6dc818a6faf8153521ce21e4e02d9ee201`.
In `Apps/Worker/InterfaceReview.swift`, `PlaceSample` selects a recorded service contact for each
endpoint. `Apps/Worker/WorkerApp.swift` accepts that input only during an isolated fixture export
and records the fraction beside the image. The existing native menu draws the whole contact,
so the place, status and spoken title agree. The review registry and its `InterfaceStateTests`
include both endpoints. `SimulatorPlaceTests` checks repeated drawings and invalid inputs.
See [the review set](REVIEW.md). The project, service, dependency pins and live views are unchanged.

### S-29 storage handoff

W1 took W0 after S-27 froze. From base `798f720e10474a134ad4e6c97af316739efaa61a`,
the app and helper compile `WorkerStorage.swift`. The helper passes its storage to
`ServiceSupervisor` at launch. The existing signed snapshot now has an optional
`storage` field. `ServiceConnection.storage` projects it for Settings, with optional
`cache`, `arena` and `evidence` strings. No new RPC, pairing operation or pin.
The 11 app-hosted ServiceLifecycleTests passed, including signed reconnect, rejected
peers and isolated scratch roots. See [storage](INSTALLATION.md#service-storage).

### S-30 Settings folders

At base `3acc05f29d93baf5da31ebac43db771c54c46f99`, W3 connected
`Apps/Worker/WorkerSettingsView.swift` to the local snapshot and updated
`Tests/WorkerAppTests/SettingsTests.swift`. The same worker held W0 serially for
`Apps/Worker/InterfaceReview.swift` (fixture paths), `Resources/Localizable.xcstrings`
(four keys in five languages), [the review notes](REVIEW.md) and this record.
The service, project membership and dependency pins are unchanged.

### S-34 paired artifact receiver

W1 with W0 exclusive service and pin integration. Core 4638947 is the landed
S-10 revision Control uses. PairingStore allows presentation and product
offers. PairingService creates one ProductLane per authenticated connection
using WorkerServiceMain's S-29 cache and ReadinessService.artifactCapabilities.
ControllerFixtureStream.feed supports scripted reads in ArtifactAdmissionTests.
All 18 hosted artifact tests passed, including replay, corruption and a paused bulk read.
S-33 must share the presentation when integrating authority. No renewal,
execution, local RPC, lease or adapter changes. See [artifact admission](ARTIFACTS.md).

## S-31 — Recover an earlier service’s reservation

Sole W1 worker with serial W0 integration on `2341eb0883157d9747dd916bf4cdd000ed2a4bbe`.
The admission coordinator and adapter supply private grant evidence to the executor,
journal and authority supervisor. Shared changes cover the ReadinessCollector pin,
the admission fixture recorder and transcripts, the recovery recording, tests,
and admission, recovery, readiness, acceptance and agent guidance. Core stays at
4638947. See [the lease pin](ADMISSION.md#what-decides). No project membership,
startup, executor helper pin, paired route or host acceptance change.

## S-32 — Record the process started by the adapter

The sole W1 worker held W0 serially on `3081b8262927dc358af4cec83437091090bfc6c1`.
The execution owner, journal supervisor, process inspector and its fixture now
support the [pinned v3 handoff](EXECUTION.md#the-pinned-adapter-child).
Seven recordings belong only to the hosted tests. The service composition, Core
and lease pins, signing and rollout stay unchanged. No host was activated.

## B-13 — Check the installed invocation

The sole W1 worker held W0 serially on `e495fd78e0babc34865d6be7e020060d7ab8f100`.
`PartitionExecutor` and the recorded runner now use the six-field invocation from
the existing adapter pin at `9975a357cbc1db0c9be42d2d1e289b3c70087142`.
`UnitExecutionTests` covers the installed path and ordered selection. Core stays
at `4638947c58f66454081ffd53fe159fa9a020ba0d`. No service wiring, admission,
project, launch or pin change. The paired order remains with S-35.

## S-33 paired authority handoff

The sole W1 worker held W0 serially at `ce2932832cd39350fb07699cc20e5daca8b35eb3`.
`ServiceLifecycle.swift` opens `ServiceAuthority` on the S-29 journal, sharing
`AdmissionService.coordinator` for prior claims. The paired route in
`ControllerConnection.swift` passes one authenticated lane to `onControl`.
`PairingStore` admits the two additional operations. `AuthoritySupervisor`
retains Core’s receiver and `RecoveryJournal` records the last accepted renewal
sequence. See [recovery](RECOVERY.md) and the signed `RecoveryTests` replay.
S-35 must share this authority, local owner, cache and admission coordinator.
No project, signing, menu, RPC or pin changes. Core
`4638947c58f66454081ffd53fe159fa9a020ba0d` includes the S-09 contract.
No live dispatch or paired-host acceptance.

## S-35 unit order handoff

W1 held W0 exclusively on `c5cf7050634067b1612c52957fe57a2b395df16e` for the
project and Core S-11 pin, paired stream, admission owner and execution journal.
The Control S-94 sequence at `74d5b6ae7eb4fd1b54137346842eb23d6affbef6` is
replayed with a recorded child in `UnitExecutionTests`. S-36 should take the
result of `ServiceAuthority.execution` once and keep the original binding and
order key from the journal. See [execution](EXECUTION.md). No menu, RPC,
signing or live enrollment change.

## S-36 receipt handoff

W1 held W0 serially at `115343b176dcd0bb9f4142bcfdf0081ef6791a4a`.
Project membership adds `PairedReceiptTransport` to app and helper. Project and
resolution pin Core `c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b`.
`ProductLane.route` and `PairingStore.frame` now accept authenticated checkpoints.
`ServiceAuthority.submit` collects each completed order once and `attach` resumes
the journal on a fresh presentation. `ReceiptTransport.deliver` separates paired
streams from the item fixtures. No RPC, menu, deployment or permission change.
Signed `ReceiptTests` and the paired order replay in `UnitExecutionTests` exercise
the handoff. See [evidence](EVIDENCE.md) for the disconnect fence and Studio limits.

## S-37 local control handoff

W1 held W0 serially at `2f62acd16adbfc78375151dae7f45cde0c6a86b4`.
The signed transport's `localControl` takes `status`, `pause` or `resume` and
returns the acknowledged `DrainStatus`. The helper restores a single owner for
admission, execution and receipt settlement. No project or pin change.
W3 can use this reply in S-38. Treat transport failure as unavailable and check
`recorded` before claiming persistence. S-39 still owns both stop actions and
the service stop callback. See [local control](DRAIN.md#signed-local-control).

## S-38 live menu handoff

W3 held W0 serially at `352304ffbc8aad1b9690a3b3158d5d219534e4f7`.
The product lane announces a validated transfer to the service owner until
delivery settles. A matching admitted partition supplies the title if available.
When transfer precedes admission the menu identifies the partition explicitly.
Testing starts with the accepted order and the result is the partition's own
execution report. These observations are local to the current service lifetime.
The signed snapshot carries the work and mode to the existing menu connection.
Settings, the footer and both pin checks stay in place. Dependency metadata
now matches the existing resolved Core revision. The review catalogue reuses
the existing translations and launcher. No new project membership.
S-39 must keep the verified session check and add both explicit stop requests.

## S-39 local stop handoff

W3 held W1 drain and W0 integration serially at `c587b6c500356ad01c3df93b2ef960ac2d58d4a3`.
The signed snapshot includes the active attempt and drain holds. The two
[local stop actions](DRAIN.md) share the existing client and catalogue. The
service owns its final stop. Admission and evidence settle before that stop
can succeed. The existing Settings action still stops an idle service.
No project membership, signing, entitlement, pin or opt-in changed.
## S-53 short-display handoff
W3 held W0 serially at `7351cb1cef4da0f1cf3e9be65ce069516bddf527`, the only worker live in the repository.
The shared paths touched are `Apps/Worker/WorkerApp.swift` (the fixture options accept the short-display
review names and the export passes their height), `WorkerServiceMenu` in `Apps/Worker/ServiceConnection.swift`,
`Apps/Worker/WorkerMenu.swift` (the new `ShortDisplay` budget and `ShortDisplayColumn` beside `MenuFooter`),
`Apps/Worker/InterfaceReview.swift` (`NativeServiceMenuCapture`, the short names and their review states),
`docs/REVIEW.md` and `docs/ACCEPTANCE.md`. W3's own `Apps/Worker/WorkerSettingsView.swift` and
`Tests/WorkerAppTests/InterfaceStateTests.swift` and `SettingsTests.swift` (its reader skips the scroll area) change too. No Swift file, string, colour set, exporter,
launcher, signing, entitlement, pin or project membership changed. The Core pin is unchanged.
