# Signalbox Worker — Slices

Build v1.0.0 — One trusted simulator worker. S-01 has a local candidate; every Landed cell remains empty. Construction stops at a usable, evidenced Worker, with separate real-host and human acceptance still required. [SPEC.md](SPEC.md) wins over this file; [ROADMAP.md](ROADMAP.md) holds feature scope. External IDs are qualified by repo and resolved in [integration ownership](docs/INTEGRATION.md). The first local walking skeleton waits only for core contracts, not a real Control service.

## About this file

`/cut-slices` writes it, one milestone at a time. `/do-slice` builds one row; `/work-slices`
builds the current version's rows in order. It has no frontmatter or direct dashboard
lane. Roadmap reconciliation reads its completion records to derive parent-feature
progress; every slice still carries what the next agent cannot work out alone.

### A slice

A slice is a unit of **construction**, not of product. One roadmap feature usually becomes
several. Each slice:

- **goes through every layer the repo has** and ends in something a person can watch
  happen — never "the model, then later the view";
- **fits one session** — read the brief, write the code and its tests, verify, land. A
  slice that needs two was cut wrong; split the row;
- **leaves the app building and running** when it lands. No screen half-wired, no model
  without its store.

### The table

| Column | Holds | Rule |
|---|---|---|
| `ID` | `S-NN` | Allocated in sequence, **never reused, never renumbered**. A struck ID is done; that is the only completion marker. |
| `Slice` | A short name | `Dynamic lighting, slice 3` is a slice; `Dynamic lighting` is a feature. |
| `Done when` | What a person sees happen, or a value that comes out | **Observable.** "Lighting improved" is not a `Done when`. |
| `Depends on` | Slice IDs, open decisions (`D-NN`), and data that must exist first | A slice whose decision is open, or whose data no earlier slice creates, is not ready. `—` when none. |
| `Landed` | `YYYY-MM-DD` | Empty until struck. |

### The brief

**Every slice has one.** It is keyed by ID so it is greppable, it sits in the order of the
table, and it carries these fields in this order. 15–35 lines: **links and traps, not
copied prose** — the agent can open the spec; it cannot open the decision you made while
cutting.

| Field | Holds |
|---|---|
| **Feature** | The roadmap row this serves, as written there, and its stable `F-NN` ID in `ROADMAP-LINKS.md`. Several parent features may be named. |
| **Owns** | Files created or changed. The collision map is built from this. |
| **Context** | What the builder cannot derive: the spec section (linked), decisions already ruled, landed code to reuse rather than rebuild, the trap that has bitten here before. |
| **Tests** | One line per behaviour the slice introduces, each a test that would **fail without this slice**; the edges the design implies; the suite and test file it belongs in; any seam that does not exist yet. User-facing strings name the five locales. |
| **Demonstrate** | How a person sees the `Done when` in the shipping app — the launcher, the clicks, what appears. |
| **Out of scope** | What the next slice does instead, so this one does not sprawl into it. |

A missing test seam is **its own slice, ordered first** — never "tests to follow". A
behaviour that genuinely cannot be tested here is named under **Tests** with the reason,
not left out.

**When a slice lands** its row is struck and stays in the table, and its brief moves,
heading struck, to `docs/slices/<version>.md` — `~/.claude/scripts/archive-slices.py`,
which `/work-slices` runs at the end of every run. This file holds the table and the open
briefs; `git grep -n 'S-NN' -- SLICES.md docs/slices/` finds a brief in either.

---

Read [LANES.md](LANES.md) before claiming a row. Each slice has one lane and each lane has at most one active worker. Dependencies and pending host acceptance still govern eligibility. Shared project, entry points, catalogues and test seams require the integration handoff described there; a lane assignment alone grants no parallel editing rights.

## v1.0.0 — One trusted simulator worker

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
| S-01 | A fixture job reaches the native menu | A labelled fixture job appears with its supplied title and explicit unpaired state in a native Worker snapshot | signalbox-core:S-01, signalbox-core:S-02, signalbox-core:S-07 | | W0 |
| S-02 | The service outlives its menu app | Closing and reopening the client reconnects to the same per-user service session | S-01 | | W0 |
| S-03 | Only the paired Studio can assign work | A paired outbound connection accepts the pinned Studio and refuses unknown or revoked identities | S-02, signalbox-core:S-03 | | W1 |
| S-04 | Readiness says why work cannot start | The menu reports actual capability, contact age and a concrete eligibility blocker | S-03, signalbox-core:S-02, signalbox-core:S-03, signalbox-core:S-07 | | W1 |
| S-05 | Competing jobs wait for the same simulator | Two competing requests plus a local unmanaged simulator admit at most one laptop simulator | S-04, signalbox-core:S-03; claude-config authoritative local lease/admission adapter | | W1 |
| S-06 | Only the exact artifact becomes runnable | A transferred artifact enters the cache only after manifest, content and toolchain validation | S-05, signalbox-core:S-04 | | W1 |
| S-07 | One unit partition runs without rebuilding | An admitted unit partition returns its actual executed tests and raw result location | S-06, signalbox-core:S-04, signalbox-core:S-05; claude-config test-without-building/result adapter | | W1 |
| S-08 | A receipt retains the full test evidence | The Studio receives a current-attempt receipt with raw results, identities and bounded logs | S-07, signalbox-core:S-06 | | W1 |
| S-09 | Lost authorization fences the owned attempt | An expired or superseded attempt stops only its owned process and cannot later satisfy a gate | S-08, signalbox-core:S-05 | | W1 |
| S-10 | Pause drains without losing active work | Pause refuses new work while an admitted attempt finishes and remains observable | S-09 | | W1 |
| S-11 | A declared simulator UI partition uses its local gate | An opted-in simulator UI attempt waits behind the Worker UI gate before running | S-10, signalbox-core:S-04; accepted real unit from S-07 and paired whole gate from S-08; claude-config UI adapter proof | | W2 |
| S-12 | Native states earn a consolidated first look | A labelled native capture set shows every Worker state in both appearances with acceptance still explicit | S-10, signalbox-core:S-07 | | W3 |
| S-13 | Signed hosts drain and recover safely | The real paired hosts complete the recorded lifecycle and failure checklist without weakening local verification | S-02, S-03, S-04, S-05, S-06, S-07, S-08, S-09, S-10, S-11, S-12; qualified paired Control and claude-config adapter acceptance | | W0 |

### S-01 — A fixture job reaches the native menu

**Feature** F-01 — Native menu app and persistent per-user service, mapped in `ROADMAP-LINKS.md`.

**Owns** new `SignalboxWorker.xcodeproj`, `Apps/Worker/`, `Services/WorkerService/FixtureSession.swift`, `Tests/WorkerTests/FixtureSessionTests.swift`, executable `test/run.sh`, `tools/run-worker.sh`, `tools/export-worker-snapshots.sh` and launcher documentation.

**Context** Use [native application](SPEC.md#native-application-and-lifecycle) and core’s S-01 deterministic seams, S-02 identities and S-07 presentation projections. No code/test neighbours exist today: establish Swift Testing, injected clock/roots/process/transport/executor and labelled fixture mode before live execution. Record the exact core commit; fake controller fixtures are a permanent test seam, not temporary production dispatch. No observer, lease or simulator is acquired by opening the app.
Dependencies: signalbox-core:S-01, signalbox-core:S-02, signalbox-core:S-07. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- fixture transcript produces supplied repository/work title and unpaired/idle/unknown states without inventing identifiers;
- clock, filesystem, transport and executor fakes cannot touch real lease roots or launch a process;
- a headless native export retains fixture labels and long-title accessibility text; String Catalogs include en/es/de/fr/ja;
- executable test/run.sh actually runs the new behavioural tests; no placeholder success command.

**Demonstrate** Run the newly documented launcher in fixture mode; export a native menu/popover image and state record headlessly. Confirm one supplied job and Unpaired are visible; mark it fixture evidence.

**Out of scope** Live service registration is S-02; real network pairing is S-03; no claimed live execution.

**Construction checkpoint 2026-12-06:** Native app and headless fixture PNG/state exports are built on `codex/signalbox-worker-s01-20261206`. App-hosted tests stalled before main twice and were stopped with exit 2; no test pass, coverage or landing is claimed. Row remains open. Resume from `/Users/greg/BuildDrive/runs/signalbox-work-project-20261206/signalbox-worker-S-01-receipt.md` before starting another candidate.

### S-02 — The service outlives its menu app

**Feature** F-01 — Native menu app and persistent per-user service, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/ServiceLifecycle.swift`, `Apps/Worker/ServiceConnection.swift`, app/helper signing and LaunchAgent configuration, `Tests/WorkerTests/ServiceLifecycleTests.swift`, `docs/INSTALLATION.md`.

**Context** Follow [lifecycle](SPEC.md#native-application-and-lifecycle), using authenticated same-team/client XPC and SMAppService. Establish real signing and bundle identities from the developer setup; do not guess them from this plan. The core fixture clock/session seam is from S-01. A revoked service permission is a setup state, never Ready. Closing UI, stopping service and logout are different events.
Dependencies: S-01. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- closing/reconnecting a fake UI preserves service session and active work; a second client uses that supervisor;
- wrong-client XPC identity is refused and absent/revoked registration projects a concrete setup state;
- service stop without active work terminates only its owned process; active-work drain policy remains S-10;
- lifecycle/error labels and accessibility names have en/es/de/fr/ja entries; actual system permission dialogs require signed-host evidence.

**Demonstrate** Use the documented signed installation procedure, close/reopen the client and retain service session evidence. Where real host approval is unavailable, retain pending lifecycle acceptance rather than substituting a fixture.

**Out of scope** Pairing S-03 and active-work drain S-10; notarization/release uploads are not authorized.

### S-03 — Only the paired Studio can assign work

**Feature** F-02 — Secure pairing and truthful readiness, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/PairingStore.swift`, `Services/WorkerService/ControllerConnection.swift`, `Apps/Worker/PairingView.swift`, `Tests/WorkerTests/PairingTests.swift`, pairing sections of `docs/INSTALLATION.md`.

**Context** Reuse [pairing](SPEC.md#pairing-and-transport) and core S-03 framed/trust contracts, pinned at implementation. Control’s complementary pairing endpoint is required for real paired acceptance, not fixture-backed construction. Network.framework initiates outbound mutual TLS; secure storage is per user. Discovery and matching-code display do not grant trust by themselves.
Dependencies: S-02, signalbox-core:S-03. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- approved short-lived pairing pins exactly one controller; expired approval and changed identity require a new pairing;
- unpaired/revoked peer, unsupported protocol major, malformed/oversized frame and wrong operation are refused;
- reconnect uses pinned identity; no Worker listener or arbitrary shell-command operation is exposed;
- bounded transfer cannot block control traffic; secure-key material never enters diagnostic output;
- pairing/setup/error strings have en/es/de/fr/ja entries; real certificate/XPC enforcement needs signed paired-host evidence.

**Demonstrate** Against a deterministic controller fixture, record successful approved connection and each rejection. Then record real mutual-TLS pairing with Control when its endpoint is available, without marking fixtures as that acceptance.

**Out of scope** Readiness S-04, simulator admission S-05 and artifact execution S-06/S-07.

### S-04 — Readiness says why work cannot start

**Feature** F-02 — Secure pairing and truthful readiness, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/ReadinessCollector.swift`, `Services/WorkerService/HeartbeatPublisher.swift`, `Apps/Worker/ReadinessView.swift`, `Tests/WorkerTests/ReadinessTests.swift`.

**Context** Follow [readiness](SPEC.md#readiness-and-live-state). Read host tools/runtime/power/storage and authoritative lease observation through narrow adapters; never acquire/reap/prune state while observing it. Core provides ordered snapshots and capability models. Use the S-01 injected clock and fake roots. Contact freshness and execution authorization are independent; S-09 owns expiry.
Dependencies: S-03, signalbox-core:S-02, signalbox-core:S-03, signalbox-core:S-07. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- exact Xcode/runtime/architecture mismatch, missing tools, unreadable lease source, pressure/low disk and external-power loss prevent new readiness;
- explicit battery preference is retained; process-alive alone cannot become Ready;
- 10-second heartbeat and significant event emission retain sequence; stale/unavailable transitions preserve last-known work;
- out-of-order/restarted sequence requests full reconciliation instead of showing idle; observer failures are isolated;
- all setup/contact/count labels have en/es/de/fr/ja entries; filesystem fingerprints prove observation did not mutate inputs.

**Demonstrate** Replay capabilities, power loss, missing runtime and contact gaps; export the native blocker and last-contact age with corresponding structured snapshots. Later measure actual healthy-host freshness against the system bound during S-13 acceptance.

**Out of scope** Simulator ownership S-05 and authority expiry S-09; no per-slice timing or benchmark.

### S-05 — Competing jobs wait for the same simulator

**Feature** F-03 — One globally admitted simulator, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/AdmissionCoordinator.swift`, `Services/WorkerService/LeaseAdapter.swift`, `Tests/WorkerTests/AdmissionTests.swift`, `docs/ACCEPTANCE.md` admission checklist.

**Context** Use [global admission](SPEC.md#global-admission-and-owned-resources). claude-config must first land its pure authoritative observation/lease adapter; its exact prerequisite commit is recorded before implementation. One supervisor and execution user cover all repo jobs plus unmanaged local simulators. Unknown observation blocks new admission. Retain original tickets and do not forward a Studio PID as local landing entitlement.
Dependencies: S-04, signalbox-core:S-03; claude-config authoritative local lease/admission adapter. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- two simultaneous gate requests grant only one capacity claim; the second retains the same visible ticket;
- an unmanaged local simulator occupies capacity; stale/unreadable observation refuses new execution;
- only one machine/user supervisor is authoritative across clients; local and controller jobs share capacity;
- release checks machine/session/process-start ownership; foreign/stale claims cannot be released;
- no compilation slot, Studio simulator place or forged BUILD_LEASE_FRONT_PID is requested; wait/count labels cover all five locales.

**Demonstrate** Replay competing jobs and unmanaged-use fixtures and inspect claim/ticket records; real concurrent-host acceptance remains pending until two real requests and local unmanaged use are observed safely.

**Out of scope** Artifact cache S-06; no test launch or cleanup of somebody else’s simulator.

### S-06 — Only the exact artifact becomes runnable

**Feature** F-04 — Exact artifact and remote unit evidence, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/ArtifactReceiver.swift`, `Services/WorkerService/ArtifactCache.swift`, `Tests/WorkerTests/ArtifactAdmissionTests.swift`, artifact diagnostics in `Apps/Worker/`.

**Context** Follow [artifact admission](SPEC.md#immutable-artifact-admission) and reuse core S-04 manifest/eligibility checks. Control’s sender must supply the same declared package for paired acceptance; local fake chunks suffice for construction. Proposed Worker roots are injected beneath configured BuildDrive storage. Transfer, cache admission and collection are separate stages; no DerivedData/source checkout is transferred.
Dependencies: S-05, signalbox-core:S-04. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- complete chunks with matching candidate/manifest/hash/toolchain atomically publish one immutable cache object;
- corruption, truncation, incompatible runtime/architecture/Xcode build and undeclared paths are refused;
- traversal, symlink escape and absolute dependency outside declared roots never escape the fake cache;
- valid modes/symlinks/signatures remain intact; interruption does not expose partial objects;
- active objects stay pinned and size/age cleanup visits only owned unreferenced objects; transfer/error/count labels cover en/es/de/fr/ja.

**Demonstrate** Transfer a tiny declared fixture package, then a corrupt/path-escaping one; inspect admitted manifest/hash and native transfer/refusal states. Match real Studio/Worker content hashes later in S-07/S-13 acceptance.

**Out of scope** Running tests S-07; no remote build, package resolution, credential transfer or global cache cleanup.

### S-07 — One unit partition runs without rebuilding

**Feature** F-04 — Exact artifact and remote unit evidence, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/PartitionExecutor.swift`, `Services/WorkerService/OwnedProcessRunner.swift`, `Tests/WorkerTests/UnitExecutionTests.swift`, real-unit section of `docs/ACCEPTANCE.md`.

**Context** Use [execution](SPEC.md#execution-and-evidence). The existing verifier owns plan selection/residual partition and result extraction; land its remote executor adapter separately before real execution. Record adapter/core commits and declared Target/Class. Core S-05 provides attempt identities. Unit-only eligibility is enforced. S-01 fake executor exercises invocation without Xcode; real unit acceptance is a separate record, not automatically granted by landing S-07.
Dependencies: S-06, signalbox-core:S-04, signalbox-core:S-05; claude-config test-without-building/result adapter. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- only the admitted manifest/partition/current attempt produces test-without-building arguments under owned roots;
- no compile/package-resolution/sign/push command can be emitted; incompatible/UI/physical/macOS-pointer jobs are refused;
- expected identities/bundles and isolation boundaries reach the existing extractor unchanged;
- zero tests, skipped/missing bundles, deliberate failure and failed teardown retain the existing failure/inconclusive semantics;
- own process group termination preserves evidence; running/result labels cover en/es/de/fr/ja; actual Xcode execution requires real hosts.

**Demonstrate** Use fake invocation records first. On the authorized paired Studio/MacBook, run one Studio-built unit partition and one deliberate failure; retain hashes, exact counts and raw results and record real-unit acceptance explicitly.

**Out of scope** Whole-gate proof belongs to Control/Studio; S-08 collects receipts and S-11 remains disabled until real acceptance.

### S-08 — A receipt retains the full test evidence

**Feature** F-04 — Exact artifact and remote unit evidence, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/ResultCollector.swift`, `Services/WorkerService/ReceiptUploader.swift`, `Apps/Worker/AttemptDetailView.swift`, `Tests/WorkerTests/ReceiptTests.swift`.

**Context** Follow [evidence](SPEC.md#execution-and-evidence) and core S-06 completeness models; Studio revalidates raw results rather than trusting a passed boolean. Control’s receipt endpoint and claude-config aggregate verifier are separate real-gate dependencies. A scoped Worker result never issues full proof. Keep tests passed, gate passed, landed and accepted distinct; unknown aggregate status stays unknown.
Dependencies: S-07, signalbox-core:S-06. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- receipt binds epoch/run/partition/generation, candidate/manifest/environment and expected/actual test identities;
- raw xcresult and bounded log collection are complete or explicitly inconclusive; truncated/unparseable/missing evidence is not success;
- repeated upload is idempotent without erasing a failed attempt; transport interruption retains local evidence;
- diagnostic/evidence paths are resolved under approved roots and are never interpolated as shell commands;
- native outcome details retain failures and pending gate/landing/acceptance; all labels/count plurals cover en/es/de/fr/ja.

**Demonstrate** Collect a fixture receipt and failed/zero-test variants; inspect both serialized evidence and native detail. When the Studio aggregate endpoint is ready, record a complete real local+remote gate with Studio-only proof separately.

**Out of scope** Generation revocation/reconnect S-09; queue landing and full proof remain Studio responsibilities.

### S-09 — Lost authorization fences the owned attempt

**Feature** F-05 — Fenced recovery and safe pause/drain, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/AuthoritySupervisor.swift`, `Services/WorkerService/RecoveryJournal.swift`, `Tests/WorkerTests/RecoveryTests.swift`, recovery section of `docs/ACCEPTANCE.md`.

**Context** Follow [fencing](SPEC.md#fencing-and-recovery), using core S-05 transitions and the injected monotonic clock/process seam. Renewable 90-second execution authorization is separate from ordinary lease waits and contact freshness. Control durably journals before dispatch and invalidates generations. Reconnect reconciles epoch/attempt/process/claims/artifacts before admission; uncertain cleanup quarantines capacity.
Dependencies: S-08, signalbox-core:S-05. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- authorization expiry stops only the owned attempt/process group and preserves evidence before releasing confirmed claims;
- wall-clock jump/sleep cannot extend authority; controller epoch or attempt replacement rejects delayed/duplicate success;
- unconfirmed process death keeps slot unavailable; foreign/PID-reused process is never terminated;
- service restart/reconnect reconciles old claims and valid completed receipts before new work;
- genuine test failure remains failed and is never auto-retried as infrastructure recovery; recovery labels cover all five locales.

**Demonstrate** Advance fixture monotonic time and replay disconnect/restart/late-success cases; inspect fenced attempts and quarantined claims. Repeat safe failure scenarios on real hosts during S-13, with preserved logs.

**Out of scope** Pause/drain operator flow S-10; do not impose a new deadline on routine local admission waits.

### S-10 — Pause drains without losing active work

**Feature** F-05 — Fenced recovery and safe pause/drain, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/DrainController.swift`, `Apps/Worker/WorkerControls.swift`, `Tests/WorkerTests/DrainTests.swift`, stop/drain instructions in `docs/INSTALLATION.md`.

**Context** Use [lifecycle](SPEC.md#native-application-and-lifecycle) and [recovery](SPEC.md#fencing-and-recovery). Pause new work, stop service after current work and stop current work are separate operations. Reuse S-09 fencing and S-05 claim ownership. Operator controls affect this Worker’s admissions only; they do not cancel a Studio queue or another local session.
Dependencies: S-09. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- pause stops new admission while current work/heartbeat/result collection continues and its state remains visible;
- resume respects readiness and capacity instead of bypassing an existing ticket;
- stop-after-current-work persists drain intent and stops service after evidence collection;
- explicit stop-current-work fences the attempt as inconclusive, preserves evidence and releases only confirmed owned claims;
- pause/resume/draining/stopping controls and accessibility names cover en/es/de/fr/ja; native interaction uses fixture renders until real acceptance.

**Demonstrate** Replay an active attempt, pause, submit another, finish, resume and drain; export states and structured events. Observe the same sequence on real paired hosts without claiming a UI close stops service.

**Out of scope** Simulator UI S-11 and consolidated visual approval S-12; no queue cancellation or arbitrary remote controls.

### S-11 — A declared simulator UI partition uses its local gate

**Feature** F-06 — Simulator UI after real unit acceptance, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/SimulatorUIExecutor.swift`, `Tests/WorkerTests/SimulatorUIAdmissionTests.swift`, UI acceptance section of `docs/ACCEPTANCE.md`.

**Context** Follow [phase two](SPEC.md#simulator-ui-phase-two). This row is ineligible until actual unit and whole-gate acceptance evidence exists, not just landed implementations. Record exact Control/core/claude-config commits. Preserve existing UI signing/preparation, fixtures and checks; acquire local UI gate before resource/build lease. A simulator UI run is distinct from real macOS pointer automation, which stays local.
Dependencies: S-10, signalbox-core:S-04; accepted real unit from S-07 and paired whole gate from S-08; claude-config UI adapter proof. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- default remains unit-only; missing unit/gate acceptance or adapter opt-in refuses UI jobs;
- eligible UI request waits behind the existing local gate with its original ticket and ownership;
- gate/resource ordering and one-global-simulator cap remain intact; failure releases only confirmed owned claims;
- missing preparation/reference/runtime or zero-test result preserves existing inconclusive/failure semantics;
- physical-device and macOS-pointer jobs remain refused; UI-stage/wait labels cover en/es/de/fr/ja.

**Demonstrate** After the named real acceptance records exist, run one declared Target/Class simulator UI partition behind the Worker gate and retain raw results/claim order. Native pointer-driving tests cannot be run unattended by this slice.

**Out of scope** No physical-device remote execution, custom-verifier blanket opt-in or replacement of Studio landing gates.

### S-12 — Native states earn a consolidated first look

**Feature** F-07 — Reviewed native interface and real-host rollout, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Worker/` native layout/accessibility refinements, `Resources/Localizable.xcstrings`, `Tests/WorkerAppTests/InterfaceStateTests.swift`, snapshot fixtures, `docs/REVIEW.md`.

**Context** Follow [review](SPEC.md#review-and-acceptance). Use S-01 headless native exporter with actual SwiftUI renders, not model assertions or browser mockups. Export idle/busy/paused/draining/stale/offline/setup failure/failed attempt/long titles, both appearances and documented menu/settings sizes. Fixtures stay labelled. Agent inspection and test results do not grant Greg’s first-look approval.
Dependencies: S-10, signalbox-core:S-07. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- all state fixtures retain work title, stage, occupancy, contact/setup state and failure evidence;
- keyboard/focus/accessibility labels, text sizing, contrast and reduced-motion settings retain useful hierarchy;
- en/es/de/fr/ja long strings and plural counts fit exported layouts; Japanese uses no invented plural rule;
- state updates preserve selection and never replace unknown/stale data with healthy idle;
- actual composition is exported, inspected and refined; visual approval remains pending until Greg’s explicit response.

**Demonstrate** Run the native exporter, inspect/refine one consolidated evidence set and present its review index. Record Greg’s response separately; keep required revisions and approval status honest without requiring a physical Studio display.

**Out of scope** No fabricated human approval, UI test pointer capture, performance timing or release/upload.

### S-13 — Signed hosts drain and recover safely

**Feature** F-07 — Reviewed native interface and real-host rollout, mapped in `ROADMAP-LINKS.md`.

**Owns** `docs/INSTALLATION.md`, `docs/ACCEPTANCE.md`, `docs/REVIEW.md`, `Tests/WorkerTests/RolloutTests.swift` and only narrowly required rollout corrections.

**Context** Use [acceptance](SPEC.md#review-and-acceptance) and docs/INTEGRATION.md. Core contracts and each affected adapter/consumer commit must land before enabling a real queue. Control owns Studio aggregation; real queue landing is evidenced by its existing owner, never inferred by Worker. Pilot one declared adapter and leave other queues local-only. This slice implements/records rollout, not a release submission.
Dependencies: S-02, S-03, S-04, S-05, S-06, S-07, S-08, S-09, S-10, S-11, S-12; qualified paired Control and claude-config adapter acceptance. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- disabled mode leaves existing local verifier arguments/claims unchanged; enablement is explicit per worker/repo/work type;
- missing Worker/protocol/toolchain preserves local-only fallback or honest inconclusive, never partial green;
- rollout regression fixtures retain signed permission/setup failures, one-slot cap, drain and fenced recovery;
- required real-host checks include closure/reopen, duplicate UI, permission revoke, logout/restart, corrupted artifact and deliberate failing unit;
- real unit precedes UI acceptance; complete gate uses unchanged coverage/current candidate and Studio-only proof; Greg’s visual acceptance stays a separate record.

**Demonstrate** Follow the signed two-host checklist and record exact host/toolchain/core/Control/adapter/candidate/artifact/attempt IDs, results and cleanup. Verify one-slot competition including unmanaged local use, live freshness, pause/drain/disable and safe local fallback. Report each missing host or human acceptance as pending.

**Out of scope** No scheduled benchmarks, new machines, public release/upload or performance/16 GB feasibility claim without separate measured evidence.

## Parked

None. The simulator UI row remains ineligible until its explicit real-unit and paired-gate acceptance prerequisites are met.
