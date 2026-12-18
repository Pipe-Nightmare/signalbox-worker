# Signalbox Worker — Specification

Status: S-01 fixture and S-02 signed per-user lifecycle construction tested, 2026-12-06; local reconnect and idle stop demonstrated. S-03 native pairing boundary and fixture/loopback checks are constructed; real paired-host acceptance, execution and broader host/visual acceptance remain pending. This component executes eligible simulator test partitions without moving queue or verdict authority away from the Studio.

## Authority and references

The canonical system architecture is [signalbox-core/docs/ARCHITECTURE.md](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md). Shared models, wire contracts, identities, manifests and transition rules belong to that package, not copied Worker types. The original native fleet specification is the unpublished claude-config design draft; the source used for this cut is `/Users/greg/BuildDrive/codex-worktrees/verification-fleet-spec-20261205/docs/verification-fleet/SPEC.md`. Its Buildroom name and single-app-repository proposal are superseded by the requested Signalbox three-repository layout. Preserve its detailed behavioural contract.

This repo owns the native Worker app, bundled WorkerService, local XPC client, outbound network transport, platform readiness, artifact cache and execution/evidence lifecycle. Control owns Studio dispatch, journaling, aggregate verdict and dashboard. `claude-config` owns existing leases, local admission adapters, verifier partitions and result extraction. Worker calls their versioned seams; it does not replace lease policy in Swift.

## Native application and lifecycle

Use SwiftUI and AppKit for a quiet menu bar app, with `Signalbox Worker.app` bundling a per-user LaunchAgent through `SMAppService`. Proposed paths are `SignalboxWorker.xcodeproj`, `Apps/Worker/`, `Services/WorkerService/`, `Tests/WorkerTests/`, `Tests/WorkerAppTests/`, `Resources/` and `tools/`. The native project, menu, fixture seams, signed bundled helper, authenticated local client, tests, resources and launchers now exist; native pairing paths now exist; readiness paths and Core 1.1 integration now exist, as described in docs/READINESS.md; one-simulator admission paths and Core 1.2 integration now exist, as described in docs/ADMISSION.md; artifact admission paths now exist, as described in docs/ARTIFACTS.md; execution paths remain proposed. Local development identity and macOS 14 target are documented in docs/NATIVE-FOUNDATION.md. Signed per-user installation, reconnect and idle stop were exercised locally as documented in docs/INSTALLATION.md; full lifecycle and two-host rollout acceptance remain separate and pending.

One supervisor per machine/execution user survives closing or quitting the app; reopening or starting another UI instance reconnects to it through authenticated same-team/client XPC. UI closure differs from logout, reboot or permission revocation. There is no pre-login execution promise or privileged daemon. Missing/revoked service permission remains a visible setup state.

The menu icon distinguishes ready, busy, paused and unavailable without animation noise. The popover names the paired controller, active work title and transfer/testing/result stage, latest contact, single-slot occupancy, power/setup state, and Pause new work / Resume. Settings exposes pairing, eligibility, owned storage/evidence locations, service status and diagnostics. Stop service after current work drains admission; stopping current work is a separate explicit action with an inconclusive fenced attempt and retained evidence.

## Worker work visibility

The menu, spoken label and menu bar share one reading. Lead with the observed job and stage, or the next useful action when idle. Separate simulator use from permission for new work. Show a local wait only when the service reports one. An unknown cause stays unknown. Control owns queue order and merge status. Old readings lose their current status and show their age when available.

Keep Pause or Resume visible. Group stop commands by effect and confirm immediate interruption against the displayed attempt. Show pending drain and available undo. Setup retains pairing proof and one next action. Settings places routine choices ahead of diagnostics. Recorded results explain evidence eligibility separately from test outcome, delivery and cleanup.

[The interface slices](SLICES.md#v101--work-visibility-and-interface-refinement) cover native comparison. Running-menu review, Greg’s visual approval and paired-host acceptance remain separately evidenced.

## Pairing and transport

The Worker initiates and re-establishes its connection to the Studio using Network.framework and mutually authenticated TLS. Bonjour discovers a candidate; a manual LAN address is available. Neither discovery nor a running process establishes trust. Pairing requires short-lived matching verification information on both Macs and explicit approval, then pinned identities in the user’s secure storage. One Worker belongs to one controller; a changed controller identity requires re-pairing. Unpair/revoke disables future authenticated work.

Use signalbox-core’s versioned framed operations, bounded messages and chunked artifact stream. Control traffic and heartbeats must not starve behind transfer. Reject unknown/revoked peers, unsupported protocol major versions, malformed frames and undeclared paths. There is no Worker listener, arbitrary shell endpoint, shared home directory, Git credential transfer or remote compile/sign/push operation. Secrets never enter logs, URLs, artifacts or receipts.

## Readiness and live state

Publish actual CPU architecture, OS, exact Xcode build, simulator runtimes/model types, verifier/protocol versions, available storage, configured capacity and allowed work types. A process being alive is not readiness. Setup failure, memory pressure, low disk, missing runtime, incompatible tools, unavailable lease observation, sleep, logout and external-power loss are explicit states. External power is the default; battery execution is an explicit Worker preference. Pressure and disk policy stop new admissions without evicting a valid active test.

Heartbeat every 10 seconds and send significant state changes. Preserve source generation/sequence and controller receipt ordering; do not assume synchronized host clocks. The controller marks observations stale after 30 seconds and unavailable after 60; last-known work and contact age stay visible. Reconnection requests/reconciles a full snapshot when sequences disagree. A healthy source change must reach the native UI within 60 seconds, normally within 15. These are freshness requirements, not per-slice performance benchmarks.

## Global admission and owned resources

The initial 16 GB laptop contributes **one simulator globally**, across repositories, queues, controller jobs and local unmanaged simulator use. One execution user per physical Mac is enrolled initially; multiple user sessions are not additional capacity. Observe authoritative local lease/simulator state before admission. A local unmanaged simulator consumes the same capacity; unreadable state blocks new work rather than assuming idle. Never start a second simulator beside it. A cap is a resource count, not a fixed memory charge or a measured feasibility claim.

Reuse the machine-local lease and UI-gate adapters in `claude-config`. Preserve their actual tickets and order while waiting. A remote partition takes no numbered compilation slot, Studio simulator place or forged landing entitlement; never forward a Studio PID as `BUILD_LEASE_FRONT_PID`. Claims include machine/session/process-start identity. Acquire, stop, release and clean only resources owned by this attempt. Never kill a shared script name or change another session’s simulator, lease or arena.

## Immutable artifact admission

The Studio builds and prepares one immutable relocatable test package. It includes `.xctestrun`, dependent frameworks/resources and declared fixtures, with manifest hashes binding the exact candidate tree, plan/configuration, SDK/architecture, exact Xcode build and partition. Worker validates content and compatibility before atomically admitting it into its content-addressed cache. Reject missing/corrupt content, unsupported runtime/architecture, undeclared absolute dependencies, traversal and symlink escape. Preserve executable modes, valid symlinks and signatures; rewrite only declared manifest paths.

Never receive source checkouts, signing private keys, tokens, provisioned accounts, unrelated caches or the full DerivedData tree. A suite needing source fixtures must package declared files or remain local. Transfers and collection have bounded resources and separate visible stages. Active cache objects are pinned; size/age cleanup is limited to Worker-owned cache objects with no active reference, never global DerivedData, simulator devices or another product’s evidence. Resolve configured BuildDrive storage without repointing links or writing directly to a cold drive.

## Execution and evidence

Initial remote execution is opt-in unit partitions only. Validate the whole-plan partition identity and eligibility, acquire the local simulator claim, prepare one compatible owned simulator, then invoke `test-without-building` through the verifier adapter. Workers never resolve packages or compile tests. Keep suite setup/isolation boundaries, expected bundles/test identities, residual partition semantics and skip policy unchanged. A wait is a real ticket; offline transfer cannot occupy Studio execution capacity.

Return structured receipts with raw `.xcresult`, bounded logs, expected/actual bundles and tests, skip/failure identities, environment, manifest hash, controller epoch, run/partition and current attempt generation. Reuse existing result extraction and teardown checks. Zero tests, all-skipped/missing bundles, incomplete collection or parse failure are failures or inconclusive under existing semantics, never an invented success. A genuine failing test remains failed; infrastructure recovery does not retry it until green.

Only the Studio validates complete nonoverlapping coverage, unchanged candidate and current generation, aggregates the gate and writes final proof. Worker labels distinguish Tests passed, Gate passed, Landed and Accepted; a Worker partition alone can assert only its observed test result. Existing merge runners still choose/rebase candidates and push. Exit semantics remain 0 requested stages passed, 1 real failure, 2 unable to verify; a Worker receipt cannot mint a full-run pass stamp.

## Fencing and recovery

Execution authorization expires after 90 seconds without controller renewal, configurable independently of ordinary lease waiting. Use injected monotonic deadlines. On expiry stop only the owned attempt/process group, preserve evidence, confirm its process stopped, then release only its claims. If cleanup cannot be confirmed, quarantine capacity as unavailable. Control can invalidate/reassign a generation; old or duplicated results never satisfy a gate.

Sleep/disconnect/restart do not silently extend authorization. On reconnect, reconcile the controller epoch, journaled attempt, owned processes, claims and artifacts before new work. Preserve valid completed receipts for collection and leave failure history intact. Only infrastructure-inconclusive or never-started work can be rescheduled automatically by Control. Losing the UI is not losing service authority; losing service authority must not fabricate a pass or stop other queues.

## Simulator UI phase two

Simulator UI partitions remain disabled until a real remote unit partition is accepted and the paired whole-gate/result boundary is demonstrated. Then a declared UI partition uses that Worker’s local UI gate before its build/resource lease, with existing signing/preparation, fixtures and result checks. Do not infer custom gate compatibility; each adapter opts in after its own proof. macOS pointer-driving tests and physical-device jobs stay on their owning hosts. The Studio iPad remains separate device evidence and never substitutes for a simulator landing gate.

## Review and acceptance

Use native system controls/type/SF Symbols, calm semantic states, keyboard navigation, VoiceOver, system text sizing, Reduce Motion, increased contrast and light/dark appearance. Status needs text/symbols as well as colour. Colours are the Studio app's named roles with the Studio's values, kept in this repository's own asset catalogue ([D-06](DECISIONS.md)); views use those roles in place of inline system colours, and system controls keep their system chrome. String catalogs cover en/es/de/fr/ja, accessibility names and plural forms. Source work titles retain their original text.

Establish a documented native launcher and headless snapshot exporter during implementation. Fixtures must be visibly labelled. Export idle, busy, paused/draining, setup failure, disconnected/stale, failed attempt, long titles and storage/permission states in both appearances. Inspect/refine one consolidated evidence set before Greg’s first look. Actual composition needs native renders; model tests do not accept visuals. No physical display or unlocked Studio window is a prerequisite for headless fixture evidence.

Every feature remains pending until its construction, appropriate tests and separate acceptance are recorded. Real Studio/MacBook evidence must prove signed installation/pairing, closure/reopen, permission revocation/logout/restart, single-slot competition including unmanaged local use, exact artifact identity without remote compile, real remote unit/failure, complete local+remote gate with Studio-only proof, disconnect/late-result fencing, pause/drain and safe local-only fallback. UI acceptance follows real unit acceptance; Greg’s visual approval is independent. No speedup or 16 GB feasibility claim precedes measured evidence. Any representative rollout comparison is separate quiet-lease `spike` work on both hosts, never a benchmark obligation on each slice.
