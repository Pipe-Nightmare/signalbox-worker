# Signalbox Worker — Slices

The version directories below hold the live queue. Links under **Moved briefs** preserve existing references.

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

[Slice records](docs/slices/v1.0.0/). Each slice carries its status, lane and dependencies.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
<!-- tracker-records: docs/slices/v1.0.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.0.0/S-*.md bodies -->

## v1.1.0 — Verification observations

[Slice records](docs/slices/v1.1.0/) follow the existing service work. Read the [external prerequisites](docs/INTEGRATION.md#verification-observations) before claiming a local row. W1 uses one authenticated connection throughout.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
<!-- tracker-records: docs/slices/v1.1.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.1.0/S-*.md bodies -->

## Parked

None. The simulator UI row remains ineligible until its explicit real-unit and paired-gate acceptance prerequisites are met.

## Moved briefs

<a name="s-11--a-declared-simulator-ui-partition-uses-its-local-gate"></a>
- [S-11 — A declared simulator UI partition uses its local gate](docs/slices/v1.0.0/S-11.md)

<a name="s-13--signed-hosts-drain-and-recover-safely"></a>
- [S-13 — Signed hosts drain and recover safely](docs/slices/v1.0.0/S-13.md)

<a name="s-16--the-menu-stands-on-the-studios-surface-text-and-hairline-colours"></a>
- [S-16 — The menu stands on the Studio's surface, text and hairline colours](docs/slices/v1.0.0/S-16.md)

<a name="s-17--the-simulator-place-and-the-states-that-stop-work-wear-the-status-colours"></a>
- [S-17 — The simulator place and the states that stop work wear the status colours](docs/slices/v1.0.0/S-17.md)

<a name="s-18--the-menu-opens-on-this-macs-name-and-one-status"></a>
- [S-18 — The menu opens on this Mac's name and one status](docs/slices/v1.0.0/S-18.md)

<a name="s-19--an-unpaired-mac-shows-setup-as-three-steps"></a>
- [S-19 — An unpaired Mac shows setup as three steps](docs/slices/v1.0.0/S-19.md)

<a name="s-20--a-paired-macs-one-simulator-place-is-the-largest-thing-in-its-menu"></a>
- [S-20 — A paired Mac's one simulator place is the largest thing in its menu](docs/slices/v1.0.0/S-20.md)

<a name="s-21--blockers-fold-into-one-line-that-opens-on-what-to-do"></a>
- [S-21 — Blockers fold into one line that opens on what to do](docs/slices/v1.0.0/S-21.md)

<a name="s-22--a-settings-window-holds-this-macs-details"></a>
- [S-22 — A Settings window holds this Mac's details](docs/slices/v1.0.0/S-22.md)

<a name="s-23--ages-appear-only-when-contact-is-stale"></a>
- [S-23 — Ages appear only when contact is stale](docs/slices/v1.0.0/S-23.md)

<a name="s-24--the-menu-is-290-points-wide-and-ends-in-one-footer"></a>
- [S-24 — The menu is 290 points wide and ends in one footer](docs/slices/v1.0.0/S-24.md)
