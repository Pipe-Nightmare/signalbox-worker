# First-look review of the native interface

Nobody has approved how the Worker looks. This page says what there is to look at, how it is made, what was
changed after an agent looked, and where Greg's answer goes.

## Status

**Visual acceptance: pending.** Greg has not seen the set and no response is recorded.

An agent has inspected a sample of the pictures and the tests read every one of them. Neither is approval, and
no code can record one: `InterfaceReview.acceptance` is the word `pending` and a test holds it there. Only an
explicit yes from Greg, written below, changes F-07's acceptance in [the feature map](../ROADMAP-LINKS.md).

## Greg's response

None yet.

When he answers, record here his own words, the date, the folder he looked at and every revision he asks for.
A revision is open work until a later set shows it done and he says so.

## How the set is made

```sh
SIGNALBOX_WORKER_ARENA=<an arena holding a built app> ./tools/export-worker-snapshots.sh --built <new absolute folder>
```

Without `--built` it builds first, through `test/run.sh`. The script asks the built app for its review plan
(`tools/run-worker.sh --built --review-plan tsv`) and draws every state the plan names: light and dark in
English, each with its state record as JSON, then light again in Spanish, German, French and Japanese under
`locales/`. It writes `plan.tsv`, `INDEX.md` and `index.html`. **Open `index.html`**: it puts each state's six
pictures side by side under one sentence saying what the picture shows, and says at the top that acceptance is
pending. It refuses a folder that already exists.

Every picture is drawn headlessly by the app from the same SwiftUI views it shows, at two pixels to the point:
the two menus, the real one (`service-*`) and the fixture one, 290 points wide as the menu is since S-24, and every
other panel 440 points. Nothing drives the pointer, opens a window on screen, installs a service,
contacts a Studio or runs Xcode, and every picture carries a visible line saying it is a fixture.

The S-24 set is the menu hierarchy's set, made when S-24, the last of S-18 to S-24, drew both menus 290 points
wide, each ending in one footer, and is in `~/BuildDrive/evidence/signalbox-worker/S-24-review-set/`. It supersedes
the set made when S-23 made contact ages appear only when contact is stale,
`~/BuildDrive/evidence/signalbox-worker/S-23-review-set/`, whose menus are still 440 points wide with Refresh service,
Settings… and the Quitting caption at the end; the set made when S-22 moved this Mac's details out of the real menu into a Settings window,
`~/BuildDrive/evidence/signalbox-worker/S-22-review-set/`, whose current real menu still prints Current observation,
Observation age: 0 seconds ago and a controller line; the set made when S-21 folded the real menu's blockers into one line that opens on what would clear each,
`~/BuildDrive/evidence/signalbox-worker/S-21-review-set/`, whose real menu still shows the session identifier,
this Mac's facts and the battery switch, and has no Settings window; the set made when S-20
made a paired Mac's one simulator place the largest thing in its menu,
`~/BuildDrive/evidence/signalbox-worker/S-20-review-set/`, whose real menu still lists every blocker as a line under
New work blocked; the set made when S-19 showed an
unpaired Mac's setup as three numbered steps, `~/BuildDrive/evidence/signalbox-worker/S-19-review-set/`, whose
paired real menu still says occupancy and the last-known work as lines among the readiness details; the set made when S-18 made the real
menu open on this Mac's name and one status, `~/BuildDrive/evidence/signalbox-worker/S-18-review-set/`, whose
unpaired real menu still says its setup problem in a line of its own; the set made when S-17 gave the
simulator place and the states that stop work the Studio's status colours,
`~/BuildDrive/evidence/signalbox-worker/S-17-review-set/`, whose real menu still opens on the app's name and
the line Service connected; the set made when S-16 gave the menu the Studio app's palette,
`~/BuildDrive/evidence/signalbox-worker/S-16-review-set/`, which draws no state in a status colour; and the set
made when S-12 landed, `~/.claude/runs/signalbox-worker/S-12/first-look/`, which predates the palette. Greg has
looked at none of them.

## The states

The plan is `InterfaceReview.states` in `Apps/Worker/InterfaceReview.swift`. It names every fixture of every
registry exactly once, grouped by the states [the specification](../SPEC.md#review-and-acceptance) asks for; a
test fails if a fixture is added and left out.

| Group | States | What they are drawn from |
|---|---|---|
| Idle | 6 | the simulated ready icon, the real menu connected to a stand-in service, its simulator place free; the Settings window of that paired Mac; the fixture menu; readiness; admission |
| Busy | 16 | transfer and testing menus, eight samples of the place filling and draining, the real menu of a paired Mac whose simulator is held; the fixture menu with a job; the controls with work running; two admission replays; an artifact arriving |
| Paused | 4 | paused and resumed menus, the simulated paused icon and the controls, part-way through a recorded pause |
| Draining and stopped | 6 | draining and restarted menus, the controls part-way through a recorded drain; three finished drain replays |
| Stale | 2 | the real menu of a paired Mac the Studio last heard from 35 seconds ago; readiness with no fresh observation for 35 seconds |
| Offline or out of contact | 4 | readiness after a minute of silence; the fixture menu with an untrusted observation; a lost authorisation; an interrupted upload |
| Setup failure | 12 | the real menu with no service, with its configuration missing, connected with no link identity, connected with an identity and no Studio, and paired with a lease that cannot be read, and paired with three blockers, its list open; the Settings window with no service; no link identity; a missing runtime; battery power; an unreadable lease; a refused order |
| Failed or inconclusive attempt | 11 | stopped attempt menu, execution, receipt, recovery and stop-current-work replays |
| Long titles | 1 | the fixture menu with a very long supplied title |
| Storage and permission | 4 | the real menu awaiting macOS approval; three refused artifacts |
| Pairing | 5 | the Settings window of a Mac with no Studio; identity made, unpaired, a request to compare, paired |
| Finished work | 6 | completed partition menu, an admitted artifact; a passing attempt; held receipts; the end of a pause |

### What is real in a picture, and what stands in

- **`service-…` pictures are the menu a person opens today**: the product's own `WorkerServiceMenu` over its
  own `ServiceConnection`, after the connection has asked once. Only macOS's answer about the background
  service and the service's replies are stand-ins (`PreviewServiceRegistration`, `PreviewServiceTransport`).
  The session number, the pairing and the readiness shown are fixtures.
- **`settings-…` (3 pictures) are the Settings window** (S-22): the product's own `WorkerSettingsView` over the
  same connection a `service-…` picture draws, `connected`, `connected-unpaired` and `not-installed`, drawn as the
  window's view and never as a window on screen. Copy, Stop idle service and Unpair controller are drawn, never
  pressed.
- **Pairing and readiness panels** are the two sections that menu shows, each drawn alone from its fixture.
- **Admission, artifact, attempt, receipt, recovery and controls panels are built and tested but the installed
  menu does not show them yet.** Nothing in the service constructs their owners (the `remaining` items of F-04
  and F-05), so no real Worker can reach these states. They are drawn from recorded replays and labelled so.
- **`controls-working`, `controls-paused` and `controls-draining`** are the controls at one moment inside the
  same replay the drain fixtures run (`ControlsFixture`). The finished drain replays only show how each ended,
  which is never paused and never draining with work in hand.
- **`idle`, `active`, `unknown` and `long-title`** are the S-01 fixture menu, which shows supplied work and
  claims nothing about contact or occupancy.

## What does not exist to look at

- **The Settings window shows no owned storage or evidence locations.** The specification lists them, but the
  service chooses none yet, so there is nothing true to show. Since S-22 the window itself exists: see
  `settings-connected`, `settings-unpaired` and `settings-not-installed`.

## Simulator place replay (S-26)

In the Busy group, `place-0` and `place-1` show one acquisition. The fraction appears in the index
and in the English state records as `placeFraction`. Use `--place-fixture 0` or `--place-fixture 1`
with `--capture` to draw one endpoint. An ordinary capture has no fraction.

An agent inspected both appearances in `~/BuildDrive/evidence/worker-s26-20261213-163604/index.html`.
At 0 the place is hollow with an open lock and Free. At 1 it is yellow with a closed lock, Held and
the supplied job title. The twelve pictures match the corresponding ordinary `service-connected` and
`service-connected-busy` pictures byte for byte. S-26 kept live changes instantaneous.

## A place that fills and drains (S-27)

In the Busy group, follow `place-0`, `place-half`, `place-1` and then `place-release-0`,
`place-release-half`, `place-release-1`. Pass the part after `place-` to `--place-fixture` with
`--capture`. The two middle pictures already say Held with the job and Free without it respectively.
The lock changes with the word. The fill crosses the text in one pass, with different ink on each
side of the edge. Reduce Motion takes the place straight to its new state. Compare
`place-reduce-acquire` and `place-reduce-release` to the ordinary held and free menus.
English records give the sample, elapsed fraction and painted fraction separately.

The live menu changes the fill only between two confirmed current readings. A repeat leaves
the change alone, a reversal starts where the fill reached and a gap ends the change.
The first observation after a gap draws immediately. The samples exercise the same interpolation.

An agent inspected both appearances in `~/BuildDrive/evidence/worker-s27-20261213-170827/`.
See the six `strip-*.png` files and `fill-counts.txt` there. In light appearance the yellow area
grew from 0 through 40,652 to 85,099 pixels and receded through 27,902 to 0. The free place
is shorter because it has no job line. In dark appearance the middle counts were 40,648 and
27,898. Both Reduce Motion samples matched their ordinary endpoints in every exported locale.
These stills leave perceived smoothness and real host behaviour unmeasured.

## Menu bar states (S-25)

The native set at `~/BuildDrive/evidence/worker-s25-20261213-154839/index.html` shows each static icon at
the top right of a 290-point menu preview. An agent inspected these four pairs in light and dark.

| Preview | Icon | Menu |
|---|---|---|
| service-connected | Warning triangle | Eligible, execution disabled |
| service-connected-ready | Check in a circle | Eligible, enabled input simulated only for the icon |
| service-connected-busy | Closed lock | Working, one held place |
| service-connected-paused | Two vertical bars | Can’t take work, one free place |

Execution stays disabled in the installed service. Greg’s review remains pending.

The `service-work-` captures show the same supplied title during transfer, testing
and a partition result. In `paused`, testing continues while new work is paused.
In `resumed`, Pause new work returns. The records include the stand-in service’s
ordered replies. Compare them with the button and menu icon in each image.
A stale observation or disconnect marks work last known. Disconnect removes the
actions. Pause and Resume use ⇧⌘P in all five languages.

Since S-49 Pause new work or Resume keeps its own button and both stops share
one Stop… menu, whose help names each effect; a capture draws it closed. A drain
(⇧⌘D) keeps the attempt running in `service-work-draining`, lists what it waits
for and offers Undo stop and resume. A new lifetime in `service-work-restarted`
still refuses new work with the place free. Stopping only the attempt (⇧⌘. or
the menu's item) first asks in `service-work-confirm-stop`, naming the job and
its consequence, with Cancel and Stop now; nothing is sent until Stop now. In
`service-work-stop-changed` the attempt was replaced while it waited, so the
confirmation is withdrawn and the menu says nothing was stopped. A confirmed stop
leaves an inconclusive partition result in `service-work-stopped`. The menu wraps
long button labels at its usual width. The exported answers are stand-ins. The
separate journal replay tests both actions on the service owner. The open system
menu, focus returning to Stop… after Cancel, and VoiceOver on a running menu need
a live review.

## What was changed after looking (S-12)

1. **Paused and draining had no picture at all.** Every drain replay was drawn only as it ended. Three moments
   were added from inside the replay.
2. **The real menu had no fixture picture.** It could only be captured from this Mac's actual service state.
   Four states were added with stand-ins.
3. **VoiceOver was given selectable text twice and its label not at all, and a captioned row without its
   value.** A hash, a code or a path a person can select is drawn by AppKit; it was reported once switched off
   and once on, any label on it was dropped, and a row such as "Refused path" or "Failed tests" was read as its
   caption alone. Each is now said once with its caption (`View.spoken`). This was found by reading the drawn
   view's accessibility tree, not by looking at pictures.
4. **Section titles are headings** for VoiceOver, including the line that says a picture is a fixture.
5. **A released simulator place was drawn as one still waited for** (an hourglass, or a closed lock in the
   attempt panels). Each admission standing now has its own symbol.
6. **A reason new work is blocked had no symbol**, unlike every other readiness status line.
7. **Three bare identifiers gained a caption**: the controller's key fingerprint in a pairing request, the
   paired controller's identifier, and the service session number.

No string was added to the catalogue and no translation changed.

## What an agent noticed and left for Greg

These are observations, not decisions. None was changed.

- Readiness reads "Observation age: 2 seconds ago". The age is joined from two phrases rather than counted, so
  one second would read "1 seconds ago". (Since S-23 an age is one counted sentence, shown only when contact is
  stale; see below.)
- Readiness shows "Last-known work" while the observation is current, not only when it is stale.
- "External power required" appears as a small note in every readiness picture, including the ones where
  power is connected. It states the setting, and reads like a fault.
- In the stale picture "Contact stale" appears twice, once for the observation and once for the controller,
  told apart only by their symbols and the line under each. (Since S-23 it is one line, Last heard 35 s ago.)
- Raw codes sit beside their plain labels and are not translated: `escapingLink`, `simulatorUI`,
  `Order refused: workerQuarantined`.
- The pairing panel has no title of its own.
- The panels that stack controls, an attempt and its receipt are about 1,080 to 1,340 points tall. Nothing in
  the product puts them in one menu yet; when something does, that will not fit on a laptop screen as it stands.
- No picture in the set is drawn at a larger text size. The test asks for the largest size on one panel and
  holds only that no words are lost, the panel gets no shorter and nothing runs past its 440-point width; it
  does not show how the panel looks at that size, or whether the text grew.

## The Studio's palette (S-16)

Greg asked for the Studio app's colours in the Worker's menu, so the two look like one product (D-06). Every
panel now stands on the Studio's surface, near-black `#111315` in dark and `#F6F6F3` in light, and writes in
its text, caption and hairline colours, copied from `signalbox-control` S-26 into this repository's own colour
sets (`Apps/Worker/Palette.swift`). Where the menu drew the window background, primary and secondary label
colours and system dividers, it now draws those four roles; nothing else changed. No word, symbol, heading,
layout or string moved, and no state is coloured: the Studio's status colours are in the catalogue and unused
until S-17 (D-07). Buttons, the switch and the fields keep the system's own chrome and accent.

How readable each is on the surface, as a contrast ratio (WCAG 2; 4.5 to 1 is the usual floor for text):

| Role | Dark | Light |
|---|---|---|
| Text | 16.8 to 1 | 17.2 to 1 |
| Captions (secondary text) | 7.1 to 1 | 5.9 to 1 |
| Hairline (a divider, not text) | 1.4 to 1 | 1.3 to 1 |

Text is held to 4.5 to 1 by a test. The caption ratios are written here, not forced; a test fails if they
change and this table does not.

Not in any picture: the real menu's own window. Since S-24 the divider and the Quit row are inside the menu's own
footer, so the pictures draw them; only Greg's look at the real menu shows the window around them.

## The Studio's status colours (S-17)

Greg ruled that the Worker's one simulator place and the states that stop work take the Studio's status
colours (D-07, option 1). Three lines show the place: the occupancy line in readiness, `Simulators reserved` in
the admission panel and `Occupancy unknown` in the fixture menu. Each now carries its symbol on a small rounded
square, a Studio tile in miniature, mapped as the Studio maps a lease:

- **held** (a job holds the place): the square is filled with the held yellow, the symbol is written on it in
  the colour made for the yellow (`heldText`), and the words stay in the text colour;
- **free**: only the square's edge is drawn, in the free outline, so the surface shows through, with symbol
  and words in the text colour;
- **unknown or conflicting**: the edge, the symbol and the words are all in the unconfirmed violet, so a place
  nothing confirms is never drawn as a free one.

The admission panel's place is held when its snapshot is current and counts a reservation, free when it is
current and counts none, and unconfirmed otherwise. The readiness occupancy line, which had no symbol, now
carries the admission panel's own: a closed lock, an open lock and a question mark. `Current reservations
unknown` is written in unconfirmed. Both `Contact stale` lines are in the stale blue-grey. Every blocker stops
new and waiting work, so each blocker's line and `New work blocked` are in the attention colour. Results and
records stay neutral: passed, failed, refused, receipts, recovery, artifacts, the admission standings, the
controls' phases, `Contact unavailable`, `Contact unknown` and `Execution disabled`, which is this build's
standing state, not a blocker. No word, symbol, heading, string or layout was traded for a colour.

How readable each is on the surface, as a contrast ratio:

| Role | Dark | Light |
|---|---|---|
| Unconfirmed (words) | 7.2 to 1 | 5.2 to 1 |
| Stale (words) | 6.4 to 1 | 5.5 to 1 |
| Attention (words) | 6.3 to 1 | 5.2 to 1 |
| Held text on the held fill | 13.0 to 1 | 10.3 to 1 |
| Free outline (an edge, not text) | 3.8 to 1 | 3.5 to 1 |
| Held fill (a shape, not text) | 13.0 to 1 | 1.7 to 1 |

The three word colours and the symbol on the yellow are held to 4.5 to 1 by a test. The free outline and the
held fill are written here, not forced; a test fails if they change and this table does not. In light the held
square's edge is faint against the pale surface, and its dark symbol carries it. Words are never written in the
held yellow, and the text colour is never written on it: light text on the dark yellow is 1.3 to 1.

An agent noticed, and left for Greg: in the stale and power-loss pictures the place is drawn free, a hollow
square beside "Simulator capacity observed available", because the last report said so, while the lines above
it say contact is stale or new work is blocked. The mapping follows the report's lease, as the Studio's does;
whether a stale report's place should look different is not decided here.

Not in any picture: the real menu, and whether the mark reads at a glance. Only Greg's look shows those.

## The menu's one status (S-18)

Greg's review of the real menu on 2026-12-09 found 23 lines at one weight, the setup problem said three times
and nothing about whether the Mac was working. The real menu now opens on one line: this Mac's eight-character
name, the one the Studio shows for it, beside one status word and its symbol, with `Execution disabled` as the
caption under them. Before the service has said the name, the app's own name stands in. The name can still be
selected, and VoiceOver reads it with its label, as "This Mac's name" and the eight characters. The line
`Service connected` is gone (a connected service is the status's to say), and so is the sentence about a local
TLS identity under the identity status, whose button stays. The name is no longer drawn inside the pairing panel;
the pairing pictures draw it above the panel, as the real menu is headed with it.
When the service is not installed, awaits approval, cannot be found or reports a problem, the line saying which
is drawn under the caption. Since S-19 a service still to install or allow is Setup and its first step instead,
and the line is drawn only when the service cannot be found or reports a problem.

There are seven statuses and the first that matches wins: **Service problem** (the service is not registered and
enabled, or the connection reports an issue), **Setup** (no identity, or no controller), **Out of contact** (this
Mac's observation or the Studio's last word is 30 seconds old or more), **Working** (the simulator place is held),
**Can't take work** (a blocker other than the held place's own), **Eligible** (the place is free and the
observation current) and **Unconfirmed** (anything else, including a service that has not answered yet). There
is no "Ready": nothing runs in this build. Each has its own symbol, so colour never carries it alone. Service
problem, Setup and Can't take work are in the attention colour, Out of contact in stale; Working, Eligible and
Unconfirmed are drawn as the simulator place is, on its small square, held, free or unconfirmed. The setup
steps, the larger place, the blocker list, Settings, ages and the width are later slices (S-19 to S-24).

The new state `service-connected-no-identity` is the state of Greg's screenshot: the real menu connected to a
stand-in service on a Mac with no link identity. It opens on the name and Setup.

Not in any picture: the real menu itself on a Mac, and the installed menu, which this slice did not change or
look at. Only Greg's look at the real menu shows whether it now leads with what the Mac is doing.

## Setup as three steps (S-19)

A Mac that is not yet paired now shows its setup as three numbered steps under the caption: **Install the
service**, **Create this Mac's identity** and **Pair with the Studio**. Finished steps are ticked and keep their
words; the current step is the only one with a button, drawn as the menu's one prominent control in the held
yellow with its words in `heldText` (the text colour cannot be read on the yellow); later steps are dimmed words
beside their numbers. VoiceOver is given each title with Done, Current step or Later step, so the tick and the
dimming never carry it alone. Where the current step's button would say its own title, the title is the button,
so the words are not said twice.

The steps follow states that already exist. Step 1 is current while the service is not installed (its button
installs it, as Install service did) or while macOS still needs the person to allow it (its button, Open Login
Items, opens that page of System Settings and asks the service for nothing). Step 2 is current exactly when the
pairing panel would offer to create the identity. Step 3 is current with an identity and no Studio: the address
form and its Request pairing button, then the code comparison with its two buttons and the two-minute line,
unchanged. A service configuration the app cannot find is a service problem, not a step, and a paired Mac shows
no steps. A service that has not answered yet shows none either, because the menu does not yet know its pairing.

What gave way: the registration line (Service not installed, Service approval required), the Install service
button where step 1 offers it, the Unpaired line before the service answers, and the pairing statuses a title
already says (Worker identity required, Unpaired). A failure the service reports, or Compare both Macs, is still
shown under its step. The status the menu opens on follows: a service still to install or allow is now **Setup**,
not Service problem; Service problem keeps a configuration the app cannot find and any issue the connection
reports, including a failed install. Enrolment with the lease backend is not a step, because no documented step
creates it (F-02's remaining work).

The new state `service-connected-unpaired` is a Mac connected to a stand-in service with its identity made and
no Studio: the first two steps ticked and the third current. With `service-not-installed`,
`service-approval-required` and `service-connected-no-identity` it shows the steps advancing. The pairing
pictures, which draw the pairing panel on its own, have no steps and are unchanged.

Not in any picture: that Open Login Items opens System Settings, which no test or export may do; the real menu
on a Mac; and the installed menu, which this slice did not change or look at.

## The one simulator place (S-20)

Greg's brief of 2026-12-08 made utilisation the subject of the screen. A paired Mac's real menu now draws its one
simulator place straight under the status, as wide as the menu and at least 56 points tall, the largest thing in
it, with its symbol, the word Simulator and one word inside it. **Held**: filled in the held yellow, its words in
`heldText`, with the job holding it under the word, verbatim and selectable. **Free**: only its edge, in the free
outline, the surface inside. **Unknown**, for a lease nothing confirms or one in conflict: an unconfirmed edge
hatched across inside, its words on a plate of the surface, so it is never drawn hollow as a free place is.
There is one simulator, so the place is never a count of several, and never a build slot, since the Worker never
compiles. It shows no running time: nothing reports when a hold began.

The work it names is the last-known work the service reports for the simulator. Only a current observation of a
held place names it as live; a place a current observation finds free names none; anywhere else, held or free
through a contact gap or a place nothing confirms, it reads `Last known:` and the work, so the last-known work
stays on screen through a contact gap as [the specification](../SPEC.md#readiness-and-live-state) asks. Because
the place carries them, the real menu's readiness no longer draws the occupancy line or `Last-known work` lines;
the readiness pictures, which draw that panel on its own, keep both. A Mac still in setup has no place, and its
menu does not draw those two lines either.

The status the menu opens on still draws its small mark beside Working, Eligible and Unconfirmed, as S-18 left
it. Two states were added: `service-connected-busy`, a paired Mac whose simulator is held by a supplied job
(Working), and `service-connected-lease-unknown`, a paired Mac whose lease cannot be read (Can't take work, the
place hatched). With `service-connected` they show the three places. See the S-27 samples above for the fill in motion.

Not in any picture: whether the place reads at a glance, the real menu on a Mac, and the installed menu, which
this slice did not change or look at.

## Blockers fold into one line (S-21)

The reasons this Mac cannot take work were a line each under New work blocked, at the weight of every other line.
They are now one line, **Can't take work** and its count of issues (`Can't take work · 3 issues`), in the attention
colour with the status's own symbol and a chevron, and it replaces New work blocked. In the menu a person opens
the line starts closed. Opened, it lists each blocker, still in its own words and in attention, and under each one
sentence in the caption colour saying what would clear it, and only what is true: the lease line says the lease
must be readable and this Mac enrolled with it, and (since S-44) that its owner enrols it from the installed app's command line;
pause and drain say they were asked for at this Mac; a held simulator says it is in use. Only the power blocker has
a button, **Allow work on battery**, beside it, which sets the menu's existing battery preference; no other action
was added. While that button is shown, the battery switch further down is not drawn a second time with the same
words; S-22 gives the switch its permanent home in Settings. With nothing to list, as when contact is not current,
the line is the words alone with nothing to open. `Execution disabled` stays as S-18 left it, and the count follows
each language's own plural rule.

One state was added, `service-connected-blocked`: a paired Mac with the two blockers of the menu Greg reviewed
(no environment from a Studio, no lease observation) and on battery with battery work not allowed, drawn open so
the sentences can be seen. Every other real menu draws its line closed, as a person first sees it: the busy and
lease-unknown menus read `Can't take work · 1 issue`. The readiness pictures draw their list open, with each
sentence and no button, since they set nothing.

Not in any picture: pressing the line to open it, which a picture cannot show (a test presses it, as VoiceOver
does); the real menu on a Mac; and the installed menu, which this slice did not change or look at.

## This Mac's details in Settings (S-22)

The real menu printed this Mac's details at the weight of everything else: the service session's identifier, this
Mac's key fingerprint, Xcode with its build, each simulator runtime's raw identifier and build, the free storage,
the battery switch, and the controls Unpair controller and Stop idle service. They are now in a **Settings window**,
opened from **Settings…** in the menu (or ⌘, while the menu is open), and the menu no longer draws any of them. The window has four
sections in order: **Pairing** (this Mac's name, the pairing status, its key fingerprint, the controller and Unpair
controller once paired), **Service** (what the service is doing in the menu's own words, the session identifier,
selectable with a **Copy** button, and Stop idle service), **Work** (Allow work on battery) and **This Mac**
(architecture and macOS, Xcode with its build, each runtime by the name people know it by, such as
`iOS 26.1 (23B74)`, with the raw identifier as its help text, and the free storage). Without a service the window
says Unpaired, the service's own words with no session, and that this Mac's facts are unknown.

The window reads the very connection the menu reads, so it opens no connection and asks the service nothing on a
timer; its buttons make the requests the menu's buttons made. What it shows is what that connection last heard,
from the menu's own five-second refresh or the window's own buttons.

Since S-30, **This Mac** shows the cache, working and evidence folders below free space. Each path comes
from the local service and can be selected. VoiceOver reads its translated label with the whole path.
A missing folder reads **Unavailable**. Without a storage report or after disconnecting, the window
says **Folder locations unavailable** and shows no previous paths. Compare the long evidence path in
`settings-connected` with `settings-not-installed`. The menu keeps its 290-point width and omits paths.

Choices beyond the brief's words: the paired menu's **Controller line moves too**, not only Unpair controller,
because with no address reported it printed the controller's installation identifier, which is a UUID; S-24's
footer names the paired Studio in the menu again. The power blocker's **Allow work on battery** button stays in the
open blocker list, since it is that blocker's remedy, while the switch is only in Settings. The readiness pictures
keep this Mac's facts, as what one observation found, and now name runtimes the same way Settings does. An unpaired
Mac's third setup step goes straight to the address form; the key is in Settings. Eligibility stays where it was,
in the menu's status and blocker line; Settings does not repeat it.

Three states were added: `settings-connected` (a paired Mac), `settings-unpaired` (an identity and no Studio) and
`settings-not-installed` (no service). The real-menu pictures are the slimmer menu, each ending in Settings….

Not in any picture: the window opening in front of other apps, which needs a screen (the menu brings the app
forward before it asks for the window); the window on a real Mac; and the installed menu, which this slice did not
change or look at.

## Ages only when contact is stale (S-23)

The real menu used to print a contact age on every open, built from pieces: Current observation, then "Observation
age: 0 seconds ago", then a controller line and "Last controller contact: 0 seconds ago". The joined phrase kept
English word order and had no plural, so it was wrong in German and Japanese and read "1 seconds ago" in English.
Now **current contact draws no age line in the real menu**: its status (Eligible, Working, Can't take work) already
says this Mac is in contact, and keeps the age as its **help text**, "Last heard 0 s ago", because the specification
asks the menu to name the latest contact. **Stale or lost contact draws one line**, naming the older of the two
contacts (this Mac's own observation, or its last word from the Studio): **Last heard 35 s ago**, in the stale colour
with a clock symbol. The sentence is one catalogue key with plural forms in each language and the number where that
language puts it: "Zuletzt vor 35 s gehört", "Dernier signal il y a 35 s", "最終応答は35秒前"; a single second is
spelled out ("Last heard 1 second ago"), Japanese has one form. The thresholds are unchanged: 30 seconds makes contact
stale and 60 unavailable, for the observation and the Studio alike, as the menu's Out of contact status already
used. Contact nobody has heard of keeps its own words, Contact unknown and Controller contact unknown, is never aged
and is never shown as current; Full reconciliation required stays as it was.

Choices beyond the brief's words: the **readiness pictures still say Current observation** for current contact, with
the age as its help, because a readiness picture has no status above it to say so; only the real menu drops the
line. **Lost contact (over 60 seconds) is now drawn in the stale colour too**, where S-17 left the line "Contact
unavailable" neutral: the brief puts stale and unavailable on the one line in stale, and the menu's Out of contact
status was already stale for both. The six catalogue keys only the old lines used are removed (Observation age,
seconds ago, Last controller contact, Controller contact current, Contact stale, Contact unavailable). The stale
menu fixture is late on the Studio's side, 35 seconds, while its own observation is current: the connection ages
its own observation by its own clock, so the Studio's side is the one a fixture can fix. In that picture the place
still reads Free and the line Environment eligible — execution disabled still shows under Out of contact, because
both are this Mac's own observation, which is current; that predates this slice and was left as it is.

One state was added, `service-connected-stale`; `readiness-stale` and `readiness-unavailable` now show the one line.

## The menu is 290 points wide and ends in one footer (S-24)

Both menus, the real one and the fixture one, are now **290 points wide**, where they were 440, and each **ends in
one footer**: a divider, then one row with the paired Studio in the caption colour, then **Settings…** and **Quit
menu** as two plain controls at the caption's size. Nothing follows Quit
menu. **Refresh service** is gone, because the menu already asks the service every five seconds, and so is the caption
**Quitting closes only this menu**: the button now reads Quit menu, keeps its ⌘Q shortcut, and its help text says
"Closes only this menu. The service keeps running." The scene no longer adds a divider and a Quit row of its own
under the menu; they are the footer. Text that no longer fits at 290 points wraps; no font was made smaller.

The footer names the Studio in the caption colour: the paired controller's **address** when the service reports one,
with the pairing status as its help text; **Not paired** when there is no controller. The service does not report an
address today, so a paired Mac's footer says its pairing status in words, **Paired controller** (or Controller
connected, or Paired controller unavailable). It never prints the controller's installation identifier, which is a
UUID and belongs in Settings.

Choices beyond the brief's words: the footer now says the pairing once for the whole menu, so the line a paired Mac's
menu drew above the readiness panel (the same Paired controller words), the **Unpaired** line of a menu with no
service, and the **Unpaired** label in the fixture menu's header are gone. The fixture menu ends in the same footer as
the real one, Not paired, Settings… and Quit menu, because it is the menu the app shows in fixture mode and the
scene's Quit row moved into the footer; its Settings… opens the same window over a service that is not connected.
The Settings window stays 440 points: it is a window, not the menu.

What 290 points changed elsewhere, so that text wraps between words and is never cut short or broken inside a word:
the header keeps this Mac's name and its status on one row when both fit whole, and otherwise puts the status under
the name (German and French Setup, Can't take work in most languages, and the app's own name before the service has
said this Mac's); the line Environment eligible — execution disabled, the stale age line and the third setup step's
sentence Enter the Studio address to request pairing now wrap to as many lines as they need (that sentence was cut
short with an ellipsis at the new width). The old Quit key left the catalogue; Refresh
service and the Quitting caption keep their keys because the service lifecycle test still names them.

No state was added; every `service-*` picture and the four fixture-menu pictures are drawn at the new width.

## The active job leads (S-47)
A paired Mac's real menu now reads, top to bottom: this Mac's name and its one status; the **job in hand**, its
supplied title (or **Partition · unit-a** when none was supplied) in the headline weight with its stage under it;
the one simulator place; then **one admission line** saying whether new work may start; then the actions. A transfer
or test is **Working** whatever a sampled readiness report says of the place, so a transfer onto a free place no
longer opens on Eligible. The place does not repeat a job the menu already leads with, and a place held by no reported
job names none.
The admission line is the mode the signed service acknowledged (**New work paused**, **Stopping after current work**,
with whether a restart keeps it and what a stop still waits for), the blockers with what would clear each, or
**Taking new work · Permission unknown**. A free place grants no permission: only the service's own permission report
could say **One job permitted** or **No job permitted**, and the menu asks for none. The caption **Execution disabled**
under the header and the line **Environment eligible — execution disabled** are gone from the real menu; the
pictures carry **Execution disabled** as the fixture's own caption under Fixture preview, outside the menu. A held
place's own blocker is no longer counted as Can't take work · 1 issue. The menu's Readiness section is drawn only for
contact that is late, lost or unknown, or when nothing has been observed.
## The menu bar matches the menu (S-48)
The menu bar keeps its four symbols, Ready, Busy, Paused and Unavailable, and is now one reading of the same local
evidence as the open menu. Active work is **Busy** even while new work is paused or the service is stopping after it;
the pause or drain is said beside it. VoiceOver hears the status and then what the menu says next to it, for example
**Signalbox Worker — Busy · New work paused**, **Signalbox Worker — Busy · Stopping after current work · Tests still
running · Simulator place not yet released**, or **Signalbox Worker — Unavailable · Out of contact**. An idle pause is
Paused; a finished result alone is not Busy. Ready still needs enabled execution and a current eligible observation.
A value is current only with a current observation, contact on both sides and **both ages known**: a missing age is
never taken for a fresh one, so it never yields Eligible, a current Free or Ready. A held or free place no current
observation confirms is muted with **Last known 35 s ago**, the older of the two ages, in the stale colour (or in the
held text on a held fill), and the menu then says that age once, in the place, instead of in a Readiness line. The work
it last knew stays on screen as Last known. A fresh report clears the wording. A pending stop lists **Not stopped
yet** and each hold the service reported; a service that names no cause leaves it unspecified, and nothing says a queue
position, an estimate or a wait. Each picture's state record now carries `menuBarSpoken`, the English label.
## One setup action or actionable blocker (S-50)
A blocked menu no longer folds every reason into **Can't take work · 3 issues**. The status already says Can't take
work, so the list under the simulator place now **leads with one remedy**: the blocker's own words in attention,
the sentence saying what would clear it, and its one button where it has one (Allow work on battery). The lead is
the first blocker with an action in this app, else the first a person at this Mac or its owner can clear (lease
enrolment, Xcode or storage, power, sleep, login, pause or drain), else the first other cause; a cause that clears
by waiting (no environment sent yet, memory pressure, a value that cannot be read) never leads ahead of one a person
can act on. The rest are counted on one line, **2 more issues**, in the caption colour with a chevron, heard as
expanded or collapsed; opened, it lists each other cause once with its sentence, never the lead again. With one
cause there is nothing to count. A held simulator is normal occupancy: it never leads, and alone it is said in the
text colour with no Can't take work, count or button. Readiness pictures head the list with Can't take work and
then the same lead. The count follows each language's plural and has one form in Japanese.
Setup keeps one next action. Before the service is installed or allowed, the three steps are the whole progress:
the Readiness section and Observation unknown are no longer drawn, since nothing has been observed. When a Studio
asks to pair, the third step's one prominent control is **Codes match — approve controller**, and the code is read
with both keys it covers: the Studio's, then this Mac's (S-22 otherwise leaves this Mac's key to Settings). In the
290-point menu a key is drawn in groups of eight so it wraps between groups instead of at an inserted hyphen;
VoiceOver hears it whole. A request the service has since refused (its status says Pairing failed while its store
still holds the request) shows no code, key or approve button: the failure is said under the step and the address
form with Request pairing is the way on. Two states were added, `service-connected-pending` and
`service-connected-refused`.
Not in any picture: pressing the count line (a test presses it, as VoiceOver does); a real pairing, approval or key;
the running menu on a Mac; and Greg's visual approval.
## Everyday Settings first (S-51)
The Settings window now opens on the everyday things. **Pairing** gives this Mac's name, the pairing status and the
Studio's short name; **Work** gives Allow work on battery; **Service** gives what the service is doing. **Details**
follows with what a person may be asked to compare, read out or paste: this Mac's key fingerprint, the Studio's
full installation identifier, the service session, this Mac's architecture, macOS, Xcode, runtimes and free
storage, and the three folders. Each identifier and path has its own **Copy**, which VoiceOver hears with what it
copies (Copy Cache folder). Beside its Copy the key fingerprint is drawn in groups of eight, as the pairing menu
draws it, so it wraps between groups and never at an inserted hyphen; Copy and VoiceOver have the key whole.
**Unpair controller** and **Stop idle service** end the window, below Details and away from the battery switch;
neither appears when there is nothing to unpair or stop.
The Studio's short name is the address the service reports or, with none, the first eight characters of its
installation identifier, as the Studio shows this Mac. Without a controller no Studio is named, even when an old
address is still stored. A pairing request's code and token never appear in Settings and no Copy hands them over.
Long names wrap inside the 440-point window rather than pushing the battery switch or the service's state aside.
The menu's footer gives the Studio its own line, so an address never sits between the controls. Under it,
**Settings…** and **Quit menu (service keeps running)** share one row when both fit whole, and Quit goes under
Settings… where they do not. The help still says "Closes only this menu. The service keeps running." Quit ends
the menu app and nothing else: it asks the service nothing and leaves its registration alone. No state was added.
Compare `settings-connected`, `settings-unpaired` and `settings-not-installed` with the S-50 pictures, and the footer
of every `service-*` and fixture-menu picture.
Not in any picture: pressing Copy (a test presses each, into its own record, never the pasteboard); quitting a
running menu; the window on a real Mac; and Greg's visual approval.
## Whether a recorded result counts (S-52)
An attempt panel now reads in the order a person asks. A fenced attempt leads with **Attempt fenced** and its
reason, then **Its result cannot count toward a gate**, before anything about its tests. Then one outcome (the
verdict, with no Attempt finished beside it, or Order refused and why), the checks not met, **one count line**
(3 tests run · 2 passed · 1 failed; failed and skipped only when there were any) and each failed test once, though
the attempt and its receipt both name it. Cleanup follows, so an outstanding cleanup stays in view beside a local
pass. A refusal, or an attempt that ended before any test, has no count. The receipt section says whether the
evidence is complete, its one delivery line (held, sending, interrupted, refused, withheld or not sent) and the
Studio's word on gate, landing and acceptance, which nothing here works out from the tests.
**Details**, closed, heard as expanded or collapsed, holds what was recorded and is not said above: the exit code,
each evidence file with its size and SHA-256, the partition and generation, candidate, plan, manifest hash, what
the last upload sent and the receipt reference. Long hexadecimal values are drawn in groups of eight, so they
wrap between groups rather than at an inserted hyphen; VoiceOver hears them whole. A detail that was not recorded
is left out, and with none there is nothing to open. Recovery names an attempt's fence before the attempt. No
state was added; every `execution-*`, `receipt-*`, `recovery-*` and `drain-*` picture changes and is drawn closed.
Not in any picture: Details opened (a test opens it as VoiceOver does and keeps both drawings with its results);
a real upload or recovery; the menu, which shows no result history; and Greg's visual approval.
## Every menu action stays reachable (S-53)
On a display too short for the open menu, the menu used to run past the screen's edge and take its last actions,
Settings… and Quit menu among them, with it. Now the menu is held to the room under the menu bar, less a 12-point
margin. When its content is taller, everything above the footer scrolls and the footer stays whole at the bottom,
with the Studio, **Settings…** and **Quit menu (service keeps running)**. A menu that fits keeps its natural height
with no space added, and does not scroll. The Settings window is held the same way, less its title bar, and
scrolls to **Unpair controller** and **Stop idle service**. The body is always in the scroll area on a real Mac, so
nothing typed or opened is reset when the menu starts or stops needing to scroll. Keyboard and VoiceOver order are
unchanged, the body and then the footer, and every shortcut answers while its control is scrolled out of view.
The pictures of the other states are drawn whole, as before. Six new states are drawn at a 480-point budget:
`service-short-connected` and `service-short-work-testing` (they fit, so they match their ordinary pictures),
`service-short-work-confirm-stop` at its top and `-end` scrolled to Cancel and Stop now,
`service-short-connected-blocked-end` (the tallest menu, scrolled to its last blocker), and
`settings-short-connected` at its top and `-end`. Each is drawn in both appearances and all five languages. No
string was added. Every other state's picture is unchanged from the S-52 export except for the keys and pairing
tokens each run makes afresh. An agent looking at the short pictures noticed that a scrolled edge cuts a line with
no fade or rule, and in a capture that edge sits right against the fixture's own lines; this is left for Greg. In
English the stop confirmation only just passes 480 points, so its two pictures differ by a few points; the German
and blocked pictures show the scrolling plainly.
Not in any picture: the menu on a real short display, scrolling with a trackpad or the keyboard, Tab and Full
Keyboard Access moving focus into scrolled content, VoiceOver reading it, and Greg's visual approval. These are
listed in [acceptance](ACCEPTANCE.md#short-display-menu-s-53).
## What the tests hold

`Tests/WorkerAppTests/InterfaceStateTests.swift` draws each state through the launcher's own arguments and
export, and reads the drawn view the way an assistive client does: headings, lines of text, buttons with their
help, fields and switches, each with its frame. For every state, in both appearances and all five languages:
the fixture line and "Execution disabled" are on the picture, the section headings are headings, every control
has a name, nothing reaches past the panel's edge, and nothing is said twice. Named states keep their work
title, stage, occupancy, contact and failure evidence; stale, unavailable and unknown never read as healthy or
idle; a typed Studio address survives the menu's refresh; counts follow each language's own plural rule and
Japanese has none.

Keyboard focus order needs an on-screen key window and remains untested. Contrast is held for the palette's
colours, not for each picture: `PaletteTests` holds text on the surface to 4.5 to 1 in both appearances, and the
increased-contrast check only requires the same words in the same order.

Since S-16, `InterfaceStateTests` also reads every state's four corner pixels in both appearances and requires
the Studio's surface there, finds the text, caption and hairline colours drawn in two panels, and scans the
views' source for any system colour. A pixel counts as a palette colour within one step in 255 per channel:
the export draws into a device-RGB bitmap, and that is how close the colour reads back from it. Captions are
found by their tint rather than their exact value, because their strokes never cover a whole pixel: the
brightest caption pixel in the dark fixture menu is `#969CA4`, drawn for `#9BA1A8`.

Since S-17 the tests also find the place's square in the pictures, dark and light: filled with the held colour
left of `Simulators reserved: 1` in the competing admission replay, with its symbol in `heldText`; drawn as an
edge in the free outline with the surface inside it in the eligible readiness panel; and edged in unconfirmed
beside `Occupancy unknown` in the lease-unknown readiness panel and the idle fixture menu. They find `Contact
stale` in stale, `New work blocked` and each blocker in attention, and none of the status colours in a failed
attempt, its receipt, a quarantined recovery, a refused artifact or the paused controls. A source scan holds the
status roles to the palette and the three views that draw the place, contact and blockers.

Since S-18 `MenuStatusTests` derives each of the seven statuses from plain values, with the order they win in,
and holds each to its own symbol and to a word in all five languages. `InterfaceStateTests` reads the real menu's
first lines: the no-identity state opens on the name, then Setup in the attention colour, then `Execution
disabled`, and says neither `Service connected` nor the identity sentence; the connected state opens on the name
and Eligible; the three states with no service open on the app's name, Service problem and the caption, then the
problem. In every language the real menu's status is in that language's word. The source scan counts the status
header among the views that draw the place.

Since S-19 `SetupStepsTests` derives the steps from plain values: no service and a service awaiting approval give
step 1 current, the second with the Login Items button; an enabled service with no identity gives step 2; an
identity with no controller, or a code to compare, gives step 3; a controller, a configuration the app cannot
find, or a service that has not answered gives none; and wherever there are steps exactly one is current, earlier
ones done and later ones later. Each title, standing and the Login Items label has words in all five languages.
`InterfaceStateTests` reads the four setup states, dark and light: the three titles in order straight after the
caption, one step button (Install the service; Open Login Items; Create this Mac's identity; Request pairing,
off until an address is typed), each title's standing as VoiceOver hears it, none of the lines the steps replaced,
and the button found in the pictures as the held fill with `heldText` words on it, the held colour nowhere else.
The paired and unavailable menus show no steps, and the pending pairing panel keeps its code, the controller's
key and both buttons. `MenuStatusTests` now holds a service still to install or allow as Setup.

Since S-20 `SimulatorPlaceTests` derives the place from plain values: each lease gives its role, word and symbol,
a conflict reads Unknown and is hatched, and a held place with no job named still reads Held; the job is named as
live only from a current observation of a held place, as the last known through a contact gap or where nothing
confirms the place, and not at all for a place found free; only the simulator's own record is read; the place's
words are in all five languages. `InterfaceStateTests` reads the three paired states, dark and light: the word
Simulator and the place's word straight after the caption; the place found by its own colour below the status, at
least 56 points tall, as wide as the menu and taller than any line, button or field, with its words inside it; a
band of its inside that is the surface when free, the fill when held (the job there, in `heldText`) and hatched in
unconfirmed when unknown (its word in unconfirmed and the last-known work as the last known); and no occupancy or
`Last-known work` line in the real menu, while the readiness pictures keep theirs and a Mac in setup draws no
place. The source scan counts the place's view among those that draw the place.

Since S-21 `BlockerAdviceTests` holds that every one of Core's blockers has its own one-sentence remedy with words
in all five languages, so a blocker Core adds fails there rather than showing an empty line; that only the power
blocker offers an action, Allow work on battery; and that the count has one English form for one and another for
several, carries its number in every language and has no plural in Japanese. `InterfaceStateTests` reads
`service-connected-blocked`, dark and light: drawn open, the line (a button VoiceOver hears as expanded), then each
blocker's label and its remedy, with the one button straight after the power blocker's remedy and no battery switch;
the line and the labels in attention and the remedies not; drawn closed, as the menu starts, the line alone (heard
as collapsed) with no blocker, remedy or button in the accessibility tree. The busy and lease-unknown menus count
their blocker without listing it, only the blocked fixture is drawn open, the readiness pictures list theirs open
with no button, and the blocked menu says its line and remedies in each language's own words. The list itself,
hosted offscreen and pressed as an assistive client presses it, opens on the first press and its button sets battery
work allowed once. `New work blocked` is gone, so the earlier checks for it now look for Can't take work.
Since S-50 those checks read the leading remedy instead of the one line. `BlockerAdviceTests` holds the count of the
rest (1 more issue, 3 more issues) in each language's plural, none in Japanese and no line for zero. `InterfaceStateTests`
holds that an actionable cause leads behind an informational one, that a held simulator never leads and alone asks
for no repair, that zero, one and several more causes give no line, 1 more issue and 3 more issues, that opening the
count lists every other cause once and never the lead, and that the blocked menu is heard in that order in all five
languages. For setup it holds that the menu before installation draws no readiness, that each setup state's held
fill sits on its one action and on no other button, that approval reads the code, the Studio's key and this Mac's key
together and fits the menu in every language, and that a refused request leaves no code or key and offers Request
pairing.

Since S-22 `SettingsTests` builds the Settings window from the real menu's stand-in connections and reads it as an
assistive client does: a paired Mac shows the four sections in order with every value, Unpair controller, Copy and
Stop idle service as buttons and the battery switch at the preference's value; a Mac with no Studio, or no identity,
shows Pairing with nothing to unpair; a service not installed, awaiting approval or not found shows its own words,
no session and no control. Runtime names are held for each platform, and every other shape of identifier is shown
as it is; drawn, a runtime line's help is its raw identifier. Hosted offscreen and pressed as VoiceOver presses it,
the window asks a recording stand-in for nothing until pressed, then Copy hands over the session identifier, the
switch asks for battery work allowed, Stop idle service asks to stop if idle and Unpair controller asks to revoke,
each once. `InterfaceStateTests` reads every real-menu state, dark and light: no UUID, fingerprint, Xcode version,
runtime identifier or count, storage, session or key label anywhere VoiceOver is told, help included; no switch, no
Unpair controller, Stop idle service or Copy; and a Settings… button, in each language's words. The `settings-…`
states are drawn in both appearances and all five languages like every other state.

Since S-23 `InterfaceStateTests` reads `service-connected`, dark and light: no line saying an age in any wording,
no Current observation, and the status Eligible with help "Last heard 0 s ago"; `service-connected-stale`: exactly one
age line, Last heard 35 s ago, drawn in stale, with Out of contact carrying no help; every other real menu with no
age line; the readiness pictures saying Current observation with "Last heard 2 s ago" as help, and Last heard 65 s
ago when lost; and contact nobody has heard of drawn as Contact unknown and Controller contact unknown with no age
and no Current observation. The age names the older contact, its sentence is held word for word in English, German,
French and Japanese, the stale menu says it in each language's own words, and the count has one English form for
one and another for several, carries its number in every language for 0, 1, 2, 5 and 21 and has no plural in
Japanese. A source scan refuses any view that joins a translated word, ": ", a number and more translated words, or
uses the old age keys.

Since S-24 `InterfaceStateTests` draws every real-menu and fixture-menu state, dark and light, 290 points wide (580
pixels) and fitting, and every other state 440: each ends in the Studio's words (Not paired, or the paired one's
status), Settings… and Quit menu, in that order, on one row below everything else, with nothing after Quit menu; Quit
menu's help says the service keeps running; no Refresh service and no Quitting caption anywhere. The footer is that
language's words in Spanish, German, French and Japanese, every state still fits in all five languages, and the
real menu keeps the same words in the same order with increased contrast and with the largest text, without
reaching past 290 points. The footer's words come from the pairing: Not paired with no controller, the status when
no address is reported, an address with the status as help when one is, and never the controller's identifier. The
three new keys are in all five languages, the old Quit key is out of the catalogue and no view uses it.

## Limits

A picture of a fixture shows what the views draw for a given state. It does not show that a real Worker
reaches that state, that the installed menu shows it, or that a person finds it clear. Real-host checks are in
[acceptance](ACCEPTANCE.md).

## Intermediate comparisons

Use a fresh owned build directory for each candidate. For example, set
`export SIGNALBOX_WORKER_ARENA="$(mktemp -d "$HOME/DerivedData/adhoc/worker.XXXXXX")"`
and add `--arena "$SIGNALBOX_WORKER_ARENA"` to the slice's test command.
Use `--built` only immediately after a successful check of the identical source,
resources, dependencies and Debug configuration in that exclusive directory.
Record the revision, any local changes, configuration and arena with the evidence.
After any edits or uncertainty omit `--built` and rebuild in a fresh arena.
Reuse comparison evidence only for an identical parent tree and configuration.

Before S-47 and after S-53 export the entire plan without filters. Also use the
full plan whenever shared rendering changes broadly or impact is unclear.
Intermediate commands select whole kinds from column four of the app's plan.
Extend the comma list for every affected view, including indirect users and
new fixtures. Each selected state keeps both English appearances, both records
and all four translations. A partial index cannot replace the full review.
Compare plan rows, records and thumbnail indexes first, then inspect originals
for required comparisons or suspected differences. Keep follow-up captures,
hosted checks, live evidence and outstanding approvals distinct.

Run `python3 test/export_snapshots_test.py` to check exporter selection and
indexing with a miniature plan. Check native rendering separately.
