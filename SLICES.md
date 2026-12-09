# Signalbox Worker — Slices

Build v1.0.0 — One trusted simulator worker. S-01 to S-10 establish the tested native fixture menu, signed per-user lifecycle, pairing boundary, read-only readiness, one-simulator admission, exact artifact admission, unit partition execution against recorded invocations, receipts, fencing with a recovery journal, and pause, drain and stop against stand-in service lifetimes; S-12 adds one labelled capture set of every native state for Greg's first look, which he has not yet taken; S-11 and S-13 of the first 13 slices remain open. Construction stops at a usable, evidenced Worker, with separate real-host and human acceptance still required. [SPEC.md](SPEC.md) wins over this file; [ROADMAP.md](ROADMAP.md) holds feature scope. External IDs are qualified by repo and resolved in [integration ownership](docs/INTEGRATION.md). The first local walking skeleton waits only for core contracts, not a real Control service.

Two first-link slices, S-14 and S-15, were added on 2026-12-08: without them no real Mac can hold a link identity or tell the Studio which machine is calling. Greg's ruling the same day brought the MacBook link forward, so they are taken ahead of the other open slices. Both landed on 2026-12-08. S-15: the hello names this Mac, and `signalbox-control:S-20` builds against the endpoint contract in docs/INSTALLATION.md. S-14: the menu action **Create this Mac's identity** makes this Mac's own key and certificate and the menu then shows the key's fingerprint; no real Mac has made one yet. ISSUES.md B-04 should also be fixed before a person sits at a real Mac to pair.

One palette slice, S-16, was added on 2026-12-09 under a new feature, F-08. Greg accepted a list of 38 interface improvements on 2026-12-08, and item 38, the Studio app's palette in the Worker's menu, is this repository's (D-06). The milestone was already cut, so this is the case S-14 and S-15 were: a new roadmap row that had no slice. S-16 waits for `signalbox-control:S-26`, which is planned and not built, so that the Worker copies colours that have landed; until then no slice of this feature can start. Whether the Worker's states should also take the status colours is owed a ruling (D-07) and is not cut: ROADMAP-LINKS.md names it as F-08's remaining work.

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
| ~~S-07~~ | ~~One unit partition runs without rebuilding~~ | An admitted unit partition returns its actual executed tests and raw result location | S-06, signalbox-core:S-04, signalbox-core:S-05; claude-config test-without-building/result adapter | 2026-12-08 | W1 |
| ~~S-08~~ | ~~A receipt retains the full test evidence~~ | The Studio receives a current-attempt receipt with raw results, identities and bounded logs | S-07, signalbox-core:S-06 | 2026-12-08 | W1 |
| ~~S-09~~ | ~~Lost authorization fences the owned attempt~~ | An expired or superseded attempt stops only its owned process and cannot later satisfy a gate | S-08, signalbox-core:S-05 | 2026-12-08 | W1 |
| ~~S-10~~ | ~~Pause drains without losing active work~~ | Pause refuses new work while an admitted attempt finishes and remains observable | S-09 | 2026-12-08 | W1 |
| S-11 | A declared simulator UI partition uses its local gate | An opted-in simulator UI attempt waits behind the Worker UI gate before running | S-10, signalbox-core:S-04; accepted real unit from S-07 and paired whole gate from S-08; claude-config UI adapter proof | | W2 |
| ~~S-12~~ | ~~Native states earn a consolidated first look~~ | A labelled native capture set shows every Worker state in both appearances with acceptance still explicit | S-10, signalbox-core:S-07 | 2026-12-08 | W3 |
| S-13 | Signed hosts drain and recover safely | The real paired hosts complete the recorded lifecycle and failure checklist without weakening local verification | S-02, S-03, S-04, S-05, S-06, S-07, S-08, S-09, S-10, S-11, S-12; qualified paired Control and claude-config adapter acceptance | | W0 |
| ~~S-14~~ | ~~This Mac makes its own link identity~~ | After the create action the pairing menu shows this Mac's public-key fingerprint instead of the identity-required state | S-03 | 2026-12-08 | W1 |
| ~~S-15~~ | ~~A pairing request names this Mac~~ | The menu shows the eight-character name that this Mac's hello and its readiness report both carry | S-03, S-04 | 2026-12-08 | W1 |
| S-16 | The menu stands on the Studio's surface, text and hairline colours | Every Worker state captured dark is drawn on the Studio's near-black `#111315` in the Studio's text, caption and hairline colours, and captured light in its light values | signalbox-control:S-26 landed on its `origin/master`, with the colour sets it creates | | W3 |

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

### S-16 — The menu stands on the Studio's surface, text and hairline colours

**Feature** F-08 — The Studio app's palette in the Worker's menu, mapped in `ROADMAP-LINKS.md`. Item 38 of the list in `signalbox-control` D-07; D-06 here.

**Owns** new `Apps/Worker/Palette.swift`, colour sets in `Resources/Assets.xcassets`, `Resources/Palette/studio-palette.json` (test bundle only) and `Tests/WorkerAppTests/PaletteTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; colour only in the ten existing files under `Apps/Worker/` (in `ServiceConnection.swift` only `WorkerServiceMenu`, in `InterfaceReview.swift` only its two capture wrappers, in `WorkerApp.swift` only the menu scene); `SignalboxWorker.xcodeproj/project.pbxproj`; `docs/REVIEW.md`; `docs/NATIVE-FOUNDATION.md`.

**Context** [review](SPEC.md#review-and-acceptance); D-06. Start once S-26 is struck in `signalbox-control`. Read its landed `Apps/Control/Palette.swift` and colour sets with `git show`, at one commit, and copy the role names, set names and every value and variant into this repository's own sets; share no code and edit nothing there. The roles that landed are the set (its brief lists ten). The documented values live in `studio-palette.json`: each role's dark and light sRGB value and the Studio commit read. Convert only what is drawn today: `Color(nsColor: .windowBackgroundColor)` (twelve sites) becomes surface, `.secondary` (eleven) becomes secondary text, primary text becomes text, and the eight `Divider()`s take hairline. Add no new meaning: no state is coloured today and none gains a colour, so the status roles stay defined, tested and unused until D-07 is ruled. System controls keep their chrome and accent; add no `AccentColor` set, though the build setting names one. The scene's own divider and Quit row sit outside both menus' backgrounds: put the surface under them, moving nothing. Traps: `Color("name")` with no set draws nothing and fails no test, so resolve through `NSColor(named:)`; `NativePairingCapture.render` writes a device-RGB bitmap, so measure whether an sRGB value comes back pixel-exact before asserting it, and state any tolerance; `draw` and `Drawn` are private to `InterfaceStateTests.swift`. Hub files: the S-16 palette record in `LANES.md`.
Dependencies: signalbox-control:S-26 landed. Paths marked new do not exist yet; every other path here exists.

**Tests** Swift Testing. In new `PaletteTests.swift`:
- every recorded role resolves from the catalogue, dark and light, to exactly its recorded value, and the catalogue holds no palette set the record lacks;
- dark surface is exactly `#111315` and dark held `#FFD400`, whatever the record says;
- a name with no colour set resolves to nothing, never a system colour, and `Palette` has no such role;
- text on surface meets a 4.5 contrast ratio in both appearances; secondary text's ratio is written into `docs/REVIEW.md`, not forced.
In `InterfaceStateTests.swift`, through its `draw`:
- every state in `InterfaceReview.states`, dark and light, has the surface colour at its four corners;
- no file under `Apps/Worker/` names `windowBackgroundColor`, `.secondary` or a system colour (a source scan from `#filePath`, the first in this target);
- the file's existing assertions pass untouched: no word, symbol or heading was traded for colour.
No string is added, so no locale work. Not testable: the real menu's window and Quit row, which no capture draws; that is Greg's look.

**Demonstrate** `SIGNALBOX_WORKER_ARENA=<built arena> ./tools/export-worker-snapshots.sh --built <new folder under ~/BuildDrive/evidence>` writes every state, light and dark, with `index.html`, headless. It replaces S-12's first-look set, which predates the palette and which Greg has not looked at: `docs/REVIEW.md` names the new folder, keeps the old path as superseded and leaves the status pending and his response as it stands.

**Out of scope** Status colours on the Worker's states: F-08's remaining work, waiting on D-07. Adopting a later change to the Studio's values is its own item. No appearance setting, type scale, layout change or motion; no icon forms or Settings window (F-01); no change to wording, symbols, the string catalogue or the exporter.

## Parked

None. The simulator UI row remains ineligible until its explicit real-unit and paired-gate acceptance prerequisites are met.
