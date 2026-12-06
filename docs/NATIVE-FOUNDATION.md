# Worker native fixture foundation

The Worker can show supplied work in a native menu without admitting or executing it.

## Build and test

`./test/run.sh --arena "$HOME/DerivedData/adhoc/signalbox-worker-s01"` invokes the canonical native verifier. It builds the actual app and runs app-hosted Swift Testing, including native renders and compiled translations. The scheme lists its test target directly; there is no separate test plan, package-only suite or pointer-driving UI target.

Core is a remote Swift package pinned to `4b9d449e6f9de4c06caa5d7ac65bbccff2aa322d` in the Xcode project and resolved package record. `Dependencies.json` records the same identity. No sibling checkout or copied wire models are used. The initial deployment target is macOS 14, matching Core. The local development bundle identifier is `com.signalbox.worker`; the app and tests inherit the established local Control development team. This is neither a service install nor signed two-host rollout acceptance.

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
