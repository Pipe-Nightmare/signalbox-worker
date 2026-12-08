# Signalbox Worker — Slices

Build v1.0.0 — One trusted simulator worker. S-01 to S-06 establish the tested native fixture menu, signed per-user lifecycle, pairing boundary, read-only readiness, one-simulator admission and exact artifact admission; the other seven slices remain open. Construction stops at a usable, evidenced Worker, with separate real-host and human acceptance still required. [SPEC.md](SPEC.md) wins over this file; [ROADMAP.md](ROADMAP.md) holds feature scope. External IDs are qualified by repo and resolved in [integration ownership](docs/INTEGRATION.md). The first local walking skeleton waits only for core contracts, not a real Control service.

Two first-link slices, S-14 and S-15, were added on 2026-12-08: without them no real Mac can hold a link identity or tell the Studio which machine is calling. Greg's ruling the same day brought the MacBook link forward, so they are taken ahead of the other open slices. Neither depends on the other; take S-15 first, because `signalbox-control:S-20` waits for its landed hello. ISSUES.md B-04 should also be fixed before a person sits at a real Mac to pair.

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
| ~~S-01~~ | ~~A fixture job reaches the native menu~~ | A labelled fixture job appears with its supplied title and explicit unpaired state in a native Worker snapshot | signalbox-core:S-01, signalbox-core:S-02, signalbox-core:S-07 | 2026-12-06 | W0 |
| ~~S-02~~ | ~~The service outlives its menu app~~ | Closing and reopening the client reconnects to the same per-user service session | S-01 | 2026-12-06 | W0 |
| ~~S-03~~ | ~~Only the paired Studio can assign work~~ | A paired outbound connection accepts the pinned Studio and refuses unknown or revoked identities | S-02, signalbox-core:S-03 | 2026-12-06 | W1 |
| ~~S-04~~ | ~~Readiness says why work cannot start~~ | The menu reports actual capability, contact age and a concrete eligibility blocker | S-03, signalbox-core:S-02, signalbox-core:S-03, signalbox-core:S-07 | 2026-12-08 | W1 |
| ~~S-05~~ | ~~Competing jobs wait for the same simulator~~ | Two competing requests plus a local unmanaged simulator admit at most one laptop simulator | S-04, signalbox-core:S-03; claude-config authoritative local lease/admission adapter | 2026-12-08 | W1 |
| ~~S-06~~ | ~~Only the exact artifact becomes runnable~~ | A transferred artifact enters the cache only after manifest, content and toolchain validation | S-05, signalbox-core:S-04 | 2026-12-08 | W1 |
| S-07 | One unit partition runs without rebuilding | An admitted unit partition returns its actual executed tests and raw result location | S-06, signalbox-core:S-04, signalbox-core:S-05; claude-config test-without-building/result adapter | | W1 |
| S-08 | A receipt retains the full test evidence | The Studio receives a current-attempt receipt with raw results, identities and bounded logs | S-07, signalbox-core:S-06 | | W1 |
| S-09 | Lost authorization fences the owned attempt | An expired or superseded attempt stops only its owned process and cannot later satisfy a gate | S-08, signalbox-core:S-05 | | W1 |
| S-10 | Pause drains without losing active work | Pause refuses new work while an admitted attempt finishes and remains observable | S-09 | | W1 |
| S-11 | A declared simulator UI partition uses its local gate | An opted-in simulator UI attempt waits behind the Worker UI gate before running | S-10, signalbox-core:S-04; accepted real unit from S-07 and paired whole gate from S-08; claude-config UI adapter proof | | W2 |
| S-12 | Native states earn a consolidated first look | A labelled native capture set shows every Worker state in both appearances with acceptance still explicit | S-10, signalbox-core:S-07 | | W3 |
| S-13 | Signed hosts drain and recover safely | The real paired hosts complete the recorded lifecycle and failure checklist without weakening local verification | S-02, S-03, S-04, S-05, S-06, S-07, S-08, S-09, S-10, S-11, S-12; qualified paired Control and claude-config adapter acceptance | | W0 |
| S-14 | This Mac makes its own link identity | After the create action the pairing menu shows this Mac's public-key fingerprint instead of the identity-required state | S-03 | | W1 |
| S-15 | A pairing request names this Mac | The menu shows the eight-character name that this Mac's hello and its readiness report both carry | S-03, S-04 | | W1 |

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

### S-14 — This Mac makes its own link identity

**Feature** F-02 — Secure pairing and truthful readiness, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/LinkIdentity.swift`, `Services/WorkerService/ControllerConnection.swift` (pairing action and status only), `Apps/Worker/PairingView.swift`, `Resources/Localizable.xcstrings`, `SignalboxWorker.xcodeproj/project.pbxproj`, `Tests/WorkerTests/LinkIdentityTests.swift`, the identity paragraph of `docs/INSTALLATION.md`.

**Context** Follow [pairing](SPEC.md#pairing-and-transport). `docs/INSTALLATION.md` tells the operator to provision a host identity "through the approved certificate procedure", and no such procedure or tool exists in any Signalbox repository, so no real Mac can leave **Worker identity required**. Make the key where it is used: a menu action asks the per-user service to create a P-256 key in the login Keychain, not extractable, with a self-signed certificate labelled exactly `com.signalbox.worker.tls.identity`, the label the dialer asks for and checks. The service creates it, not the menu app, so the key's access list names the process that dials and no Keychain prompt appears later. Security.framework has no public call that creates a certificate: encode one fixed-shape X.509 certificate by hand and sign it with the key rather than add a package. `signalbox-control:S-19` does the same independently; a shared home in Core is a later tidy-up, not a dependency. The Studio checks the certificate as its own anchor under Basic X.509, so give it a long fixed life. A second action leaves an existing identity untouched, because a new key would break the pin the Studio holds. Nothing is imported, exported or copied from another Mac, and the public test identity is never used on a real host.
Dependencies: S-03. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams and a Keychain seam backed by an in-memory double:
- the encoded certificate parses, passes Basic X.509 as its own anchor and yields the fingerprint the dialer computes for the same key;
- the action turns identity-required into a state carrying that fingerprint; a second action returns the same fingerprint and writes nothing;
- a locked or failing Keychain reports a concrete setup error and never falls back to another credential;
- no key bytes reach a log, exported state or capture; the action is refused from an unidentified client like the existing pairing actions;
- the action, fingerprint and error labels cover en/es/de/fr/ja; no test adds to or reads the login Keychain, so real creation is observed in Demonstrate only.

**Demonstrate** Export the native pairing menu before and after the action through the fixture seam. On a real Mac with the service installed, a person chooses the action once and the menu shows the fingerprint with no password prompt; record that observation, or the prompt if one appears, as host evidence still pending.

**Out of scope** S-15 names this Mac in its hello. No rotation, deletion or replacement of an identity, no certificate authority, no import.

### S-15 — A pairing request names this Mac

**Feature** F-02 — Secure pairing and truthful readiness, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/WorkerService/ControllerConnection.swift`, `Services/WorkerService/HeartbeatPublisher.swift` (identity source only), `Services/WorkerService/PairingFixture.swift`, `Apps/Worker/PairingView.swift`, `Resources/Localizable.xcstrings`, `SignalboxWorker.xcodeproj/project.pbxproj` (usage text only), `Tests/WorkerTests/PairingTests.swift`, the endpoint contract in `docs/INSTALLATION.md`.

**Context** Follow [pairing](SPEC.md#pairing-and-transport). The hello this Mac sends is `{version, lane, nonce}` and never says who is calling, so the Studio can pin a key but cannot tell whose readiness report it is receiving; Control refuses a report whose source machine is not the session's. Add `worker: {machine: {installationID}, instanceID}` to the hello on all three lanes. `machine` is exactly `ReadinessService.installationSource().machine`, read through that one function so the two can never differ; `instanceID` is a second identifier created once and kept beside it, stable across restarts, because Control refuses an approved Worker whose instance changed. `version` stays 1: no listener for this contract has ever existed, so there is no older peer to stay compatible with. Write the whole shape into the endpoint contract, which `signalbox-control:S-20` builds against: a 4-byte big-endian length then JSON; a hello of at most 4096 bytes; reply `{version: 1, controller, workerNonce, controllerNonce}`; code = the first four bytes of SHA-256 over workerNonce, controllerNonce, then the UTF-8 lowercase hex controller fingerprint, as eight uppercase hex characters. Control names a Worker by the first eight characters of its installation identifier, so show the same eight in the menu for a person matching two screens. The first dial to a LAN address makes macOS ask this Mac's user to allow local network access and the helper carries no usage text: add `NSLocalNetworkUsageDescription`.
Dependencies: S-03, S-04. All named source paths are proposed unless an earlier landed slice creates them.

**Tests** Swift Testing in the named test file, with S-01’s injected seams:
- the hello on each lane carries the Worker identity, and its machine equals the readiness publisher's source machine in the same process;
- both identifiers survive a service restart through the injected defaults seam;
- the hello stays within 4096 bytes and encodes in the documented key shape, checked against golden bytes;
- the menu's eight-character name equals the first eight characters of the identifier in the hello, and the pairing fixture export carries it;
- the name label and the local-network usage text cover en/es/de/fr/ja. The system's own local-network dialog cannot be tested here: macOS shows it once on a real network, so it is recorded as host evidence.

**Demonstrate** Export the pairing fixture's hello transcript, the native menu and the readiness state: all three name the same machine, the menu by its eight characters. Against a real `signalbox-control:S-20` listener the Studio's pending row shows those eight characters.

**Out of scope** The Studio's listener and approval are `signalbox-control:S-20` and S-21. No change to the code derivation, the pin or the trust checks; ISSUES.md B-05 is a separate item. No discovery and no hostname in the hello.

## Parked

None. The simulator UI row remains ineligible until its explicit real-unit and paired-gate acceptance prerequisites are met.
