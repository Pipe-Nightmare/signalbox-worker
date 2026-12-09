# Signalbox Worker — Slices

Build v1.0.0 — One trusted simulator worker. S-01 to S-10 establish the tested native fixture menu, signed per-user lifecycle, pairing boundary, read-only readiness, one-simulator admission, exact artifact admission, unit partition execution against recorded invocations, receipts, fencing with a recovery journal, and pause, drain and stop against stand-in service lifetimes; S-12 adds one labelled capture set of every native state for Greg's first look, which he has not yet taken; S-11 and S-13 of the first 13 slices remain open. Construction stops at a usable, evidenced Worker, with separate real-host and human acceptance still required. [SPEC.md](SPEC.md) wins over this file; [ROADMAP.md](ROADMAP.md) holds feature scope. External IDs are qualified by repo and resolved in [integration ownership](docs/INTEGRATION.md). The first local walking skeleton waits only for core contracts, not a real Control service.

Two first-link slices, S-14 and S-15, were added on 2026-12-08: without them no real Mac can hold a link identity or tell the Studio which machine is calling. Greg's ruling the same day brought the MacBook link forward, so they are taken ahead of the other open slices. Both landed on 2026-12-08. S-15: the hello names this Mac, and `signalbox-control:S-20` builds against the endpoint contract in docs/INSTALLATION.md. S-14: the menu action **Create this Mac's identity** makes this Mac's own key and certificate and the menu then shows the key's fingerprint; no real Mac has made one yet. ISSUES.md B-04 should also be fixed before a person sits at a real Mac to pair.

One palette slice, S-16, was added on 2026-12-09 under a new feature, F-08. Greg accepted a list of 38 interface improvements on 2026-12-08, and item 38, the Studio app's palette in the Worker's menu, is this repository's (D-06). The milestone was already cut, so this is the case S-14 and S-15 were: a new roadmap row that had no slice. S-16 waits for `signalbox-control:S-26`, which is planned and not built, so that the Worker copies colours that have landed; until then no slice of this feature can start. Whether the Worker's states should also take the status colours is owed a ruling (D-07) and is not cut: ROADMAP-LINKS.md names it as F-08's remaining work.

D-07 was ruled on 2026-12-09: Greg chose option 1, so the Worker's one simulator place and the states that stop work take the Studio's status colours. That is one further slice, S-17, added to F-08 the same day; it waits for S-16. `signalbox-control:S-26` landed on 2026-12-09 (`0b61300`), so S-16 can start now. F-08 no longer has unsliced construction: the work ROADMAP-LINKS.md named as its remaining entry is S-17, and this paragraph supersedes what the one above says about D-07.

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
| ~~S-16~~ | ~~The menu stands on the Studio's surface, text and hairline colours~~ | Every Worker state captured dark is drawn on the Studio's near-black `#111315` in the Studio's text, caption and hairline colours, and captured light in its light values | signalbox-control:S-26 landed on its `origin/master`, with the colour sets it creates | 2026-12-09 | W3 |
| ~~S-17~~ | ~~The simulator place and the states that stop work wear the status colours~~ | In the capture set the simulator place sits on a filled yellow mark where a job holds it and on a hollow one where it is free, and unknown occupancy, stale contact and each blocker are drawn in the unconfirmed, stale and attention colours, every word and symbol unchanged | S-16 | 2026-12-09 | W3 |
| ~~S-18~~ | ~~The menu opens on this Mac's name and one status~~ | The real menu in its no-identity state opens on this Mac's eight-character name beside one status word and symbol, Setup, and no longer shows the lines Service connected or A local TLS identity is required before pairing | S-17 | 2026-12-09 | W3 |
| ~~S-19~~ | ~~An unpaired Mac shows setup as three steps~~ | The real menu of a Mac with no service, no identity or no controller shows Install the service, Create this Mac's identity and Pair with the Studio as three numbered steps, the finished ones ticked and only the current one offering its button | S-18 | 2026-12-09 | W3 |
| ~~S-20~~ | ~~A paired Mac's one simulator place is the largest thing in its menu~~ | In the real paired menu the one simulator place is the largest element: a filled yellow place with the last-known job's title when held, a hollow place reading Free when available, a hatched place reading Unknown when occupancy is unknown or conflicting | S-18 | 2026-12-09 | W3 |
| ~~S-21~~ | ~~Blockers fold into one line that opens on what to do~~ | A blocked real menu shows one line, Can't take work, with its count of issues; opened, it lists each blocker with one sentence saying what would clear it, and Allow work on battery beside the power blocker | S-18 | 2026-12-09 | W3 |
| ~~S-22~~ | ~~A Settings window holds this Mac's details~~ | Settings… in the menu opens a window holding pairing, service, battery and this Mac's facts, and the menu no longer shows the session identifier, key fingerprint, Xcode build, runtime identifiers, storage or the battery toggle | S-18, S-21 | 2026-12-09 | W3 |
| ~~S-23~~ | ~~Ages appear only when contact is stale~~ | A current real menu shows no seconds-ago line, and a stale one shows one line, Last heard 35 s ago, worded in each language's own order and plural | S-18 | 2026-12-09 | W3 |
| ~~S-24~~ | ~~The menu is 290 points wide and ends in one footer~~ | Every menu capture is 290 points wide and ends in one row naming the paired Studio, Settings… and Quit menu, with no Refresh service button and no Quitting closes only this menu caption | S-22, S-23 | 2026-12-09 | W3 |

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

### S-17 — The simulator place and the states that stop work wear the status colours

**Feature** F-08 — The Studio app's palette in the Worker's menu, mapped in `ROADMAP-LINKS.md`. D-07, ruled option 1 on 2026-12-09; D-06.

**Owns** `Apps/Worker/Palette.swift` (S-16's file: the place mark and the role mappings go here, so no file joins the project); `Apps/Worker/ReadinessView.swift`; `Apps/Worker/AdmissionView.swift`; `Apps/Worker/WorkerMenu.swift` (its `Occupancy unknown` line only); `Tests/WorkerAppTests/PaletteTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `docs/REVIEW.md`; `docs/NATIVE-FOUNDATION.md`. `WorkerServiceMenu` changes only through the `ReadinessView` it embeds.

**Context** [review](SPEC.md#review-and-acceptance) ("Status needs text/symbols as well as colour"); D-07; D-06. Use the roles S-16 copied from `signalbox-control` `0b61300` (its S-26); the ruling's "needs-attention" is `attention`. Follow the Studio's mapping in its `Apps/Control/ResourceRows.swift` (`role`, `nameRole`, `tile`, via `git show`): lease `occupied` is held, `available` free outline, `unknown` and `conflicting` unconfirmed; held fills a shape and never colours words. The place is three lines. `ReadinessView`'s occupancy caption has no symbol today: make it a `Label` with `AdmissionView.symbol`'s own `lock.fill`, `lock.open` and `questionmark.circle`, words unchanged. `AdmissionView`'s `Simulators reserved` line is held when `snapshot.current` and `reserved > 0`, free when current and zero, else unconfirmed, as is `Current reservations unknown`. `WorkerMenu`'s `Occupancy unknown` is unconfirmed. The mark is a small rounded square behind the symbol: held is filled `held` with the symbol in `heldText` and the words in `text`; free is stroked `freeOutline` with symbol and words in `text`; unknown has its edge, symbol and words in `unconfirmed`. Both `Contact stale` lines in `ReadinessView` (source status; controller contact 30 to 60 seconds old) draw symbol and words in `stale`. "Stops new work" is the code's word, not a new list: every `ReadinessBlocker` in `ReadinessReport.blockers` stops new and waiting work (`AdmissionCoordinator.handle`), `paused`, `draining` and `capacityOccupied` included, so each `exclamationmark.octagon` line and the `New work blocked` line take `attention`. Neutral: every result and record (execution, receipt, recovery, artifact, admission standings, `WorkerControls` phases), `Contact unavailable`, `Contact unknown`, and `Execution disabled`, this build's standing state on every capture, not a blocker. Contrast trap: light `held` `#EBBB00` on light surface `#F6F6F3` is about 1.7 to 1, so in light the filled mark's edge is faint and its `heldText` symbol (about 10 to 1) carries it; never draw words or the symbol in `held`, nor `text` on it (dark text on `#FFD400` is about 1.3 to 1). Free outline clears 3 to 1 and the three word colours 5 to 1 in both appearances. Reuse S-16's measured pixel tolerance; `draw` and `Drawn` are private to `InterfaceStateTests.swift`. Hub files: the S-17 line of the S-16 palette record in `LANES.md`.
Dependencies: S-16 landed. Every path here exists once S-16 has landed.

**Tests** Swift Testing. In `PaletteTests.swift`:
- lease `occupied`, `available`, `unknown` and `conflicting` map to held, free outline, unconfirmed and unconfirmed, and a held line's words take `text`, never `held`;
- every `ReadinessBlocker.allCases` maps to attention, so a blocker Core adds cannot fall neutral unnoticed;
- unconfirmed, stale and attention meet 4.5 on surface, and heldText 4.5 on held, in both appearances; free outline's and light held's ratios to surface are written into `docs/REVIEW.md`, not forced.
In `InterfaceStateTests.swift`, through its `draw`, dark and light:
- `admission-competing` (its replay ends with `reserved == 1`, as `AdmissionTests` holds): the square left of `Simulators reserved: 1` is mostly held; `readiness-capabilities`: the occupancy line's square has free outline at its edge and surface at its centre;
- `readiness-lease-unknown` and `idle`: `Occupancy unknown` is drawn in unconfirmed; `readiness-stale`: `Contact stale` in stale; `readiness-missing-runtime` and `readiness-power-loss`: `New work blocked` and the blocker's line in attention;
- S-16's source scan from `#filePath`, extended: no file under `Apps/Worker/` but the four in Owns names `held`, `freeOutline`, `unconfirmed`, `stale` or `attention`, so results stay neutral;
- the file's existing assertions pass untouched, `eachStateKeepsItsTitleStageOccupancyContactAndFailure` and `increasedContrastAndLargerTextKeepTheSameWordsInTheSameOrder` included: no word, symbol or heading was traded for colour.
No string is added, so no locale work. Not testable: the real menu, which no capture draws, and whether the mark reads at a glance; that is Greg's look.

**Demonstrate** `SIGNALBOX_WORKER_ARENA=<built arena> ./tools/export-worker-snapshots.sh --built <new folder under ~/BuildDrive/evidence>` writes every state, light and dark, with `index.html`, headless; admission competing, readiness capabilities, lease-unknown, stale and missing-runtime show the five cases. It replaces S-16's set: `docs/REVIEW.md` names the new folder, keeps S-16's and S-12's paths as superseded, records the two ratios above, and leaves the status pending and Greg's response as it stands.

**Out of scope** No new fixture or review state: the admission captures already show the place held. No wording or symbol change beyond the occupancy line's added symbol; no colour on results, standings, controls or recovery lines; the menu bar icon stays F-01. A later change to the Studio's values is its own item.

### S-18 — The menu opens on this Mac's name and one status

**Feature** F-09 — A menu that leads with what this Mac is doing, mapped in `ROADMAP-LINKS.md`. Greg's ruling of 2026-12-09 ("Just cut it as slices") on the menu review of that day.

**Owns** new `Apps/Worker/MenuStatus.swift` (a pure `MenuStatus.derive(registration:issue:session:pairing:readiness:)` and its header view); `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu`'s header only); `Apps/Worker/PairingView.swift` (drop the identity sentence and the name line, which moves to the header); `Apps/Worker/InterfaceReview.swift` (`ServiceMenuFixture` gains `connected-no-identity`, and `InterfaceReview.states` its entry); `Resources/Localizable.xcstrings`; new `Tests/WorkerAppTests/MenuStatusTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `SignalboxWorker.xcodeproj/project.pbxproj`; `docs/REVIEW.md`.

**Context** [native application](SPEC.md#native-application-and-lifecycle); the review that produced this row is the menu screenshot Greg sent on 2026-12-09: 23 lines at one weight, the setup problem said three times, nothing about utilisation. Seven statuses, first match wins: Service problem (registration not `enabled`, or `connection.issue` set), Setup (no identity or no controller), Out of contact (source or controller contact stale or unavailable), Working (lease `occupied`), Can't take work (any blocker in `report.blockers` other than `capacityOccupied`, which an occupied place always raises), Eligible (lease `available`), Unconfirmed (anything else). Never "Ready": execution is disabled in this build, and `Execution disabled` stays on screen as one caption under the status, as CLAUDE.md requires. Each status is a word and a symbol, coloured through S-17's roles (attention for the first, fourth and Setup; stale; held filled for Working; free outline for Eligible; unconfirmed), never colour alone. The name is `PairingView.nameLine`'s value without its label, still selectable and given to VoiceOver through `View.spoken`. `connection.label` keeps its meaning for the record and the existing test; only what is drawn changes. Trap: new keys must exist in all five locales in the catalogue, or `WorkerStrings.text` silently falls back to the English key.
Dependencies: S-17 landed, for the roles and because it holds the same files.

**Tests** Swift Testing. In new `MenuStatusTests.swift`, `derive` over plain values:
- each of the seven statuses from its smallest input, and the precedence: an unpaired Mac with stale contact and a blocker is Setup; a paired one with stale contact and a blocker is Out of contact;
- lease `unknown` and `conflicting` with no blocker are Unconfirmed, never Eligible; lease `occupied` is Working with `capacityOccupied` or any other blocker present, and a blocker with lease `available` is Can't take work;
- every status has a distinct symbol and a key present in en, es, de, fr and ja.
In `InterfaceStateTests.swift`, through `draw`, dark and light:
- `service-connected-no-identity` shows the fixture's eight-character name first, then `Setup`, then `Execution disabled`; neither `Service connected` nor the identity sentence appears;
- `theRealMenuIsShownInEachStateItsServiceCanBeIn` gains the new fixture; its `connection.label` expectations stay as they are;
- `everyStateFitsInAllFiveLanguages` passes with the new header.

**Demonstrate** `SIGNALBOX_WORKER_ARENA=<built arena> ./tools/export-worker-snapshots.sh --built <new folder under ~/BuildDrive/evidence>`, headless; `service-connected-no-identity` is Greg's screenshot state, now opening on name and status. `docs/REVIEW.md` names the folder and leaves acceptance pending.

**Out of scope** The setup steps (S-19), the simulator place (S-20), the blocker list (S-21), moving details to Settings (S-22), ages (S-23), width and footer (S-24). No motion.

### S-19 — An unpaired Mac shows setup as three steps

**Feature** F-09 — A menu that leads with what this Mac is doing, mapped in `ROADMAP-LINKS.md`.

**Owns** new `Apps/Worker/SetupSteps.swift` (a pure step derivation and its view); `Apps/Worker/PairingView.swift` (its no-controller branches render inside step 3); `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu`: the registration line and the Install service button give way to step 1); `Apps/Worker/InterfaceReview.swift` (`ServiceMenuFixture` gains `connected-unpaired`: identity made, no controller); `Resources/Localizable.xcstrings`; new `Tests/WorkerAppTests/SetupStepsTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `SignalboxWorker.xcodeproj/project.pbxproj`.

**Context** [native application](SPEC.md#native-application-and-lifecycle), [pairing](SPEC.md#pairing-and-transport). Steps follow states that exist, nothing new: 1 Install the service (`registration` `missing`, or `approvalRequired`, whose button is Open Login Items through `SMAppService.openSystemSettingsLoginItems()`); 2 Create this Mac's identity (`PairingView.offersIdentityAction`); 3 Pair with the Studio (identity, no controller: the existing address form, then the existing code comparison with its two buttons and the two-minute line, unchanged). Registration `unavailable` is S-18's Service problem, not a step. A paired Mac shows no steps. Only the current step carries a button, drawn as the one prominent control in hazard yellow with `heldText` on it (S-17's contrast trap: never `text` on `held`); later steps are dimmed words, finished ones ticked with a symbol and their words kept. Every action is the existing closure in `WorkerServiceMenu`; add no service operation. Enrolment with the lease backend is not a step: no documented step creates it (F-02's remaining work), and inventing one would show a button that does nothing.

**Tests** Swift Testing. In new `SetupStepsTests.swift`:
- `missing` gives step 1 current; `approvalRequired` gives step 1 current with the login-items action; `enabled` with no identity gives step 1 ticked and step 2 current; identity with no controller gives step 3 current; a candidate keeps step 3 current; a controller gives no steps;
- exactly one step is current in every case, and `unavailable` gives none.
In `InterfaceStateTests.swift`, through `draw` and `Reader`, dark and light:
- `service-not-installed` has one button, Install the service; `service-connected-no-identity` one, Create this Mac's identity; `service-connected-unpaired` shows the address fields and Request pairing; each lists the three step titles in order;
- `pairing-*` states still show the code, the controller fingerprint and both approval buttons;
- step titles and the login-items label exist in all five locales.
Not testable: that the login-items button opens System Settings, which a test must not do; the demonstration names it.

**Demonstrate** The exporter as in S-18, headless: not-installed, approval-required, connected-no-identity and connected-unpaired show the three steps advancing.

**Out of scope** Enrolment (F-02); the paired menu (S-20); the pairing protocol (B-05).

### S-20 — A paired Mac's one simulator place is the largest thing in its menu

**Feature** F-09 — A menu that leads with what this Mac is doing, mapped in `ROADMAP-LINKS.md`. Greg's brief of 2026-12-08: utilisation is the subject of the screen.

**Owns** new `Apps/Worker/SimulatorPlaceView.swift`; `Apps/Worker/Palette.swift` (the hatch for unknown, beside S-17's place mark); `Apps/Worker/ReadinessView.swift` (drop the occupancy caption and the Last-known work lines the place now carries); `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu` places it under the header when paired); `Apps/Worker/InterfaceReview.swift` (`ServiceMenuFixture` gains `connected-busy` and `connected-lease-unknown`); `Resources/Localizable.xcstrings`; new `Tests/WorkerAppTests/SimulatorPlaceTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `SignalboxWorker.xcodeproj/project.pbxproj`.

**Context** [readiness](SPEC.md#readiness-and-live-state), [global admission](SPEC.md#global-admission-and-owned-resources). There is one simulator, globally (CLAUDE.md "Boundaries"): never a count "of N" and never a build slot, since the Worker never compiles. My first mock-up on 2026-12-09 drew "3 of 4 simulators" and "1 of 2 build slots"; both were wrong. Occupancy is `report.lease` (`LeasePresentation`: `occupied`, `available`, `unknown`, `conflicting`), mapped as S-17 mapped it: held, free outline, unconfirmed, unconfirmed. The title is the last-known work from `contact.source.values.resources[...].jobKey`, verbatim and selectable, given to VoiceOver through `View.spoken`; when contact is not current it reads Last known, never as live. No running time: nothing reports when the hold began, and an invented clock is a lie. Unknown is hatched and says Unknown, never drawn hollow (the repo's rule that unknown is never free). The place is at least 56 points tall, the only large shape in the menu, its word and symbol inside it. Held fills `held` with words in `heldText`. Trap: `draw` and `Drawn` are private to `InterfaceStateTests.swift`; reuse S-16's pixel tolerance.

**Tests** Swift Testing. In new `SimulatorPlaceTests.swift`:
- each lease value maps to its role and word; `conflicting` reads Unknown;
- a title from a stale contact carries Last known; no title with lease `occupied` still reads Held, not Free.
In `InterfaceStateTests.swift`, through `draw`, dark and light:
- `service-connected-busy`: the place's centre is mostly `held` and its title is the fixture's job; `service-connected`: the place's edge is free outline and its centre surface; `service-connected-lease-unknown`: its centre is neither surface nor `held`, and Unknown is drawn;
- the place is the tallest element in each paired state (frames read through the drawn view);
- `Occupancy unknown` and `Last-known work` no longer appear in the real menu; readiness-kind captures keep their own lines;
- new words in all five locales.

**Demonstrate** The exporter as in S-18, headless: connected, connected-busy and connected-lease-unknown show the three places.

**Out of scope** Motion on the place (filling on acquire, draining on release) is F-09's remaining work: a capture draws only the final frame, so no slice can demonstrate it headless. No waiting-ticket display; admission captures keep theirs.

### S-21 — Blockers fold into one line that opens on what to do

**Feature** F-09 — A menu that leads with what this Mac is doing, mapped in `ROADMAP-LINKS.md`.

**Owns** new `Apps/Worker/BlockerAdvice.swift` (an exhaustive switch from `ReadinessBlocker` to one remedy key); `Apps/Worker/ReadinessView.swift` (the blocker lines and New work blocked become one disclosure); `Apps/Worker/InterfaceReview.swift` (`ServiceMenuFixture` gains `connected-blocked`, the screenshot's two blockers plus `externalPowerRequired`, drawn open); `Resources/Localizable.xcstrings`; new `Tests/WorkerAppTests/BlockerAdviceTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `SignalboxWorker.xcodeproj/project.pbxproj`.

**Context** [readiness](SPEC.md#readiness-and-live-state). Blockers are Core's `ReadinessBlocker` (signalbox-core `Sources/SignalboxCore/Readiness.swift`, nineteen cases); their labels live in `Services/WorkerService/ReadinessCollector.swift` and stay as they are. Each remedy is one sentence of what would clear it, and only what is true: `leaseUnavailable` says this Mac is not yet enrolled with the lease service and that no step in the app does this yet (F-02's remaining work); `paused` and `draining` say who stopped work; `capacityOccupied` says the simulator is in use. Only `externalPowerRequired` gets a button, Allow work on battery, calling the existing `setBattery(true)`; add no other action. The summary line is attention-coloured with a symbol and replaces New work blocked; its count uses the plural pattern of `AttemptDetailView.count`. The disclosure starts closed in the menu and takes an `expanded` parameter so a capture can draw it open. `Execution disabled` stays as S-18 left it.

**Tests** Swift Testing. In new `BlockerAdviceTests.swift`:
- every `ReadinessBlocker.allCases` has a remedy key, present in en, es, de, fr and ja, so a blocker Core adds fails here rather than showing an empty line;
- only `externalPowerRequired` offers an action;
- `%lld issues` has one form for one and another for several in English, contains its number in every locale, and has no plural categories in Japanese (as `countsFollowEachLanguagesOwnRule` checks).
In `InterfaceStateTests.swift`, through `draw` and `Reader`:
- `service-connected-blocked` drawn open: the summary, then each blocker's label followed by its remedy, then one button, Allow work on battery;
- drawn closed: the summary line only, with no blocker label in the accessibility tree;
- `New work blocked` no longer appears in the real menu; `eachStateKeepsItsTitleStageOccupancyContactAndFailure` is updated for that word only.

**Demonstrate** The exporter as in S-18, headless: `service-connected-blocked` open, with the remedies.

**Out of scope** Fixing any blocker's cause; the battery toggle's permanent home is S-22's Settings window.

### S-22 — A Settings window holds this Mac's details

**Feature** F-09 — A menu that leads with what this Mac is doing; and F-01 — Native menu app and persistent per-user service, whose Settings window it builds. Both mapped in `ROADMAP-LINKS.md`.

**Owns** new `Apps/Worker/WorkerSettingsView.swift`; `Apps/Worker/WorkerApp.swift` (a `Settings` scene and the menu's Settings… item); `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu` loses the session identifier and Stop idle service); `Apps/Worker/PairingView.swift` (the fingerprint and the paired branch's Controller and Unpair move); `Apps/Worker/ReadinessView.swift` (the capabilities block and the battery toggle move); `Apps/Worker/InterfaceReview.swift` (a `settings` review kind and its states); `Resources/Localizable.xcstrings`; new `Tests/WorkerAppTests/SettingsTests.swift`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `SignalboxWorker.xcodeproj/project.pbxproj`; `docs/REVIEW.md` (its "There is no Settings window" gap).

**Context** [native application](SPEC.md#native-application-and-lifecycle): Settings exposes pairing, eligibility, owned storage and evidence locations, service status and diagnostics. Sections: Pairing (name, fingerprint, controller, Unpair controller), Service (status, session identifier selectable with a Copy button, Stop idle service), Work (Allow work on battery), This Mac (architecture, macOS, Xcode with its build, each runtime humanised as `iOS 27.0 (24A434)` with the raw identifier as help text, available storage). Storage and evidence locations are not shown: the service chooses none yet (CLAUDE.md), so they stay F-01's remaining work. Every value comes from `ServiceConnection` as today; the window reads the same `@StateObject` the menu does, so it adds no connection or poll. Trap: a menu-bar app without a Dock icon opens its Settings window behind the frontmost app; use `@Environment(\.openSettings)` (macOS 14) and activate the app, and check that API against the SDK rather than recalling it. The exporter draws whatever `--review-plan` lists, so a new kind needs no exporter change; captures render the view, never a window (the build Macs are headless).

**Tests** Swift Testing. In new `SettingsTests.swift`, building the view from `ServiceMenuFixture` connections:
- `connected` shows the four sections in order with their values, and Unpair controller and Stop idle service as buttons;
- a runtime identifier renders humanised and keeps the raw identifier as help;
- an unpaired connection shows Pairing without Unpair; a disconnected one shows Service with its registration words and no session.
In `InterfaceStateTests.swift`, through `draw` and `Reader`:
- no real-menu state shows a UUID, a fingerprint, `Xcode`, `com.apple.CoreSimulator`, `Available storage` or the battery toggle; each shows a Settings… control;
- `settings-*` states are drawn in both appearances and all five languages, and `theReviewSetNamesEveryFixtureOnceAndClaimsNoApproval` covers them.
Not testable here: the window opening in front, which needs a screen; Greg's look covers it.

**Demonstrate** The exporter as in S-18, headless: `settings-connected` and `settings-unpaired` beside the slimmer real menu. `docs/REVIEW.md` replaces the no-Settings gap with the folder.

**Out of scope** Storage and evidence locations and the menu bar icon's four forms (F-01's remaining work); Pause new work and Resume (F-05's remaining work); the footer layout (S-24).

### S-23 — Ages appear only when contact is stale

**Feature** F-09 — A menu that leads with what this Mac is doing, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Worker/ReadinessView.swift` (the contact lines); `Apps/Worker/InterfaceReview.swift` (`ServiceMenuFixture` gains `connected-stale`); `Resources/Localizable.xcstrings`; `Tests/WorkerAppTests/InterfaceStateTests.swift`; `Tests/WorkerTests/ReadinessTests.swift` (its label list near line 434, for the keys this removes and adds only).

**Context** [readiness](SPEC.md#readiness-and-live-state). Today a current observation prints Current observation, Observation age: 0 seconds ago, and a controller line, every time, built by concatenating `text("Observation age") + ": " + n + " " + text("seconds ago")`: English word order, no plural, wrong in ja and de. Keep the thresholds `ReadinessView` already uses (stale at 30 s, unavailable at 60 s, for source and controller alike). Current: no age line; S-18's status already says the Mac is in contact. Stale or unavailable: one line, the older of the two contacts, as a whole format key, `Last heard %lld s ago`, with plural variations per locale, in the stale colour with a symbol. The spec asks the menu to name the latest contact, so a current age is kept as help text on the status, not dropped. Unknown contact keeps its existing words; it is not stale and is never shown as current. `Full reconciliation required` stays as it is.

**Tests** Swift Testing. In `InterfaceStateTests.swift`, through `draw` and `Reader`:
- `service-connected` shows no line containing `seconds ago`, `s ago` or `Observation age`, and its status carries the current age as help;
- `service-connected-stale` shows exactly one `Last heard 35 s ago` line, in stale; `readiness-unavailable` shows its line for an age over 60 s;
- `Last heard %lld s ago` contains its number in every locale for 0, 1, 2, 5 and 21, differs between 1 and 2 in English, and has no plural categories in Japanese;
- no source under `Apps/Worker/` concatenates a translated word with `": "` and a number (a source scan from `#filePath`, as S-16's).
In `ReadinessTests.swift`: the label list drops the removed keys and names the new one, nothing else.

**Demonstrate** The exporter as in S-18, headless: connected (no age) beside connected-stale (one line).

**Out of scope** The controller's address line (S-24's footer); any change to the thresholds or to how contact is measured.

### S-24 — The menu is 290 points wide and ends in one footer

**Feature** F-09 — A menu that leads with what this Mac is doing, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Worker/ServiceConnection.swift` (`WorkerServiceMenu`: width, the footer, and removal of Refresh service and the Quitting caption); `Apps/Worker/WorkerMenu.swift` (width); `Apps/Worker/WorkerApp.swift` (the scene's own `Divider` and Quit button move into the view's footer); `Apps/Worker/PairingView.swift` (`NativePairingCapture.render` takes a width, defaulting to today's 440 for the non-menu kinds); `Resources/Localizable.xcstrings`; `Tests/WorkerAppTests/InterfaceStateTests.swift`.

**Context** [native application](SPEC.md#native-application-and-lifecycle): closing or quitting the menu must not stop the service, so the button reads Quit menu, with help text saying the service keeps running, and the caption goes. Refresh service goes because `WorkerServiceMenu`'s `.task` already refreshes every 5 seconds. The footer is one row: the paired controller's address (or Not paired), Settings… from S-22, and Quit menu, keeping the `q` shortcut. The spec requires the menu to name the paired controller, which is why the address stays here after S-22 moves the rest. `render` hard-codes 440 points in its frame and 880 pixels in its bitmap; both must follow the width. Trap: German and French are the longest; at 290 points a line that fitted at 440 may now clip, and `everyStateFitsInAllFiveLanguages` is what catches it, so let text wrap rather than shrink the font.

**Tests** Swift Testing. In `InterfaceStateTests.swift`, through `draw` and `Reader`:
- every `service-*` and `menu-*` capture is 290 points wide (580 pixels); other kinds stay 440;
- every real-menu state ends with the footer: the controller's address or Not paired, then Settings…, then Quit menu, and no element follows Quit menu;
- no real-menu state has a Refresh service button or the text `Quitting closes only this menu`;
- `everyStateFitsInAllFiveLanguages` and `increasedContrastAndLargerTextKeepTheSameWordsInTheSameOrder` pass at the new width;
- Quit menu and Not paired exist in all five locales, and the old Quit key is removed from the catalogue only if nothing else uses it.
Not testable: that quitting leaves the service running, which `ServiceLifecycleTests` already holds; the real menu's window chrome, which no capture draws.

**Demonstrate** The exporter as in S-18, headless: the whole review set at its new width. `docs/REVIEW.md` names the folder as the menu hierarchy's set and leaves acceptance pending.

**Out of scope** The menu bar icon's forms (F-01); motion (F-09's remaining work).

## Parked

None. The simulator UI row remains ineligible until its explicit real-unit and paired-gate acceptance prerequisites are met.
