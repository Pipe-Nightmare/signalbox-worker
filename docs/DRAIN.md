# Worker pause, drain and stop

Someone at this Mac can ask three separate things of the Worker's own work. None of them
implies another.

| Control | What it does |
|---|---|
| **Pause new work** | Nothing new begins. Work already running finishes, is renewed, is collected and is reported exactly as if nothing had been asked. |
| **Stop service after current work** | The same, and then the service stops itself, once nothing of its own is left running, reserved, waiting or uncollected. |
| **Stop current work** | The running attempt loses its authority now. Its tests are stopped, it is inconclusive, and everything it left is kept. It pauses nothing. |
| **Resume** | Work is taken again, subject to readiness and the one simulator place. |

The menu offers Pause new work or Resume (⇧⌘P) as its own button when the signed
local service reports an accepting, paused or draining mode; while draining it
reads Undo stop and resume. Both stops share one Stop… menu: Stop service after
current work (⇧⌘D) while accepting or paused, and Stop current work now (⇧⌘.)
while an attempt is running. The immediate stop first asks, naming the job and
its consequence; Cancel sends nothing. Only a confirmation of the same service
lifetime and attempt, read from a current observation, sends it, carrying the
attempt shown. A snapshot that no longer matches withdraws the confirmation and
says nothing was stopped. The labels and spoken hints distinguish both actions in
all five languages. A pending request disables the controls. A lost connection
removes them until a fresh snapshot arrives. Only an acknowledged change updates
the menu.
A warning identifies any request the journal could not record. No real host has
been activated or accepted. See [acceptance](ACCEPTANCE.md).

These controls reach this Worker's own admissions and nothing else. They cancel nothing
in the Studio's queue and touch no other session on this Mac. Closing the menu app is
none of them: it never stops the service.

## What decides

Core's attempt authority already has the rule, and the Worker uses it instead of keeping
one of its own. While admission is paused or draining, Core assigns nothing and goes on
renewing and completing what it had.

`DrainController.swift` is the owner around that rule, as `AuthoritySupervisor.swift` is
the owner around expiry. It adds what Core cannot know: what the lease backend still
holds in this service's name, whether an attempt's evidence has been collected, and
whether the service really stopped.

## Pause

- A new simulator request is refused with the reason **Paused**, before the lease
  backend is asked.
- An order for an attempt that has not begun is refused as **Not taking new work**. Its
  reservation stays where it was, and the same order runs after a resume.
- The running attempt is not touched. The Studio's renewals are honoured, its result is
  read, its evidence is collected and its receipt is sent.
- A request already waiting for the simulator keeps its ticket and its place in line. It
  is not put to the lease backend while paused, and nothing is given back.
- The readiness report carries the blocker, so the Studio is told at the next heartbeat.

## Resume

Resuming removes the pause and nothing else. Readiness still blocks, the one simulator
place still queues, and a ticket that was waiting is served before a newer request.

## Stop service after current work

Everything a pause does, and then:

1. Tickets this service is still waiting on are withdrawn, each only when the lease
   backend answers that it is cancelled.
2. A reservation no attempt began is released, only when the lease backend answers that
   it is released. The backend does that only if it finds the simulator shut down; this
   control stops no simulator.
3. The service is told to stop when nothing is left. Until then the status names what is
   in the way:

| Shown | Still there |
|---|---|
| Tests still running | Core holds an attempt as current. |
| Evidence not yet collected | An attempt of this service lifetime ended and its owner has not said its evidence is dealt with. |
| Receipt still being sent | An upload is under way. |
| Simulator place not yet released | A reservation the lease backend has not confirmed given back. |
| Waiting request not yet withdrawn | A ticket the lease backend has not confirmed withdrawn. |
| Simulator admission unknown | What the lease backend holds is not known, so nothing is assumed free. |
| Service still holds work | The service's own stop refused. |

Why it gives things back first: the pinned lease backend refuses every later request on
this Mac while a ticket or a reservation made by a service that has gone is on record,
and nothing can clear it ([recovery](RECOVERY.md), Limits). A service that stopped with
one would leave this Mac unable to take work.

The stop itself is the service's own atomic one (`ServiceSupervisor.stopDrained`). It
refuses while the service holds any work, and nothing forces it.

After the service is told to stop, no control changes anything in that service
lifetime. A failed attempt stays a failure: its receipt is sent before the stop.

## Stop current work

The running attempt is fenced with the reason **Stopped on this Mac**, through the same
path as any other loss of authority ([recovery](RECOVERY.md)):

- the execution adapter stops the test process group it started, and only that;
- the owner stops the one simulator the attempt reserved, and the place comes back only
  when the lease backend confirms it;
- Core records the attempt as inconclusive, whatever its tests had shown. It is never a
  pass;
- the evidence the run left is not touched. The only file added is the simulator stop's
  own log;
- its receipt is collected and withheld. The Studio is not contacted.

When the adapter cannot confirm its process group is gone, nothing is stopped and
nothing is released, and the Worker takes no new work. A service asked to stop after
that does not stop.

The Worker is not paused by this. The next attempt of the same partition may be
admitted straight away.

## What is written down

The request is kept in the recovery journal beside the attempts, so a restart comes back
the same: still paused, or still stopping. A journal written before this existed has no
such entry and reads as taking work.

- Asking for less work takes effect even when the journal cannot be written. The status
  then says **Not recorded — a restart forgets it**.
- Asking for more work — a resume, or a pause that calls off a stop — takes effect only
  once it is written. Otherwise it is refused, and the log says so.

A helper started on demand with a stop on record refuses work. Its local endpoint
can answer status and Resume. A reconnect leaves the record in place. A successful
explicit installation that reads a draining service requests the same Resume.
An interrupted attempt remains inconclusive after restart. The helper recovers its
partition identifier from the journal without inventing a title.

## What a person sees

`WorkerControls.swift` shows what is in force, whether it is recorded, the current
attempt, what is in the way of a stop, the latest sixty-four requests in order, and one
button per control that can do something now. Each button has its own accessibility
name and a hint saying what it does. Stop current work is offered only while an attempt
is running. All of it is in en, es, de, fr and ja.

## Signed local control

The client reads the signed helper's session before sending an action. A signature
check can reject a reply after a request has already reached the peer. Starting
with a read and carrying the session ID on the next call keeps a change from
reaching an unverified peer or applying to a replacement service. The listener
requires the same user and signed Worker client. An immediate stop also carries
the full attempt identity shown at the click, including its generation. A bare
request or delayed click targeting another attempt is refused. A controller
frame has no route to these actions.

The helper restores one drain owner from its journal or creates it at the first
authenticated presentation. Until then the local control endpoint is unavailable.
Closing the client, losing the connection and restoring a controller never resume
work. The next readiness publication and each new admission read the same mode.

The serial outbox settles each collection, even when there was no usable result.
It holds a forthcoming upload across the gap before the journal records sending.
Each upload settles separately, including interruption, retry and refusal. A new
presentation can retry kept bytes without collecting them again. See the
[receipt handoff](EVIDENCE.md) for the Studio's disconnect fence.

## Limits

- Settings keeps Stop idle service. Pending evidence or a batch of returning
  uploads prevents both an idle stop and the final drain callback.
- A stop cannot complete while a reservation remains quarantined or held.
- No real service has been paused or stopped this way.

## Fixtures

`tools/run-worker.sh --built --drain-fixture <name> --drain-scratch <existing owned
directory> --capture <new png> --state <new json>` replays one sequence through the real
drain owner, supervisor, journal, coordinator, executor, collector, uploader and the
service's own stop, with recorded stand-ins for the adapter, the lease backend, this
Mac's processes, the Studio and the moment the service would exit. It stops no service
and no process, runs no test and contacts no Studio, and says so in what it exports
(`serviceStopped: false`, `processSignalled: false`, `xcodeInvoked: false`,
`studioContacted: false`).

| Name | Shows |
|---|---|
| `pause` | Paused mid-run: another request refused, the attempt renewed twice and passed, its receipt held; resumed, the request admitted; then stopped after current work. |
| `drain` | Stop after current work asked mid-run: the waiting ticket withdrawn, a failing attempt finished and collected, and only then the stop. |
| `stop-current` | Current work stopped: fenced, inconclusive, evidence kept, receipt withheld, and the next attempt admitted. |
| `stop-held` | The test process will not leave: nothing released, and a stop asked afterwards does not happen. |
| `restart` | The service is started again after its stop: still stopping, still refusing, and it stops again. |

`tools/export-worker-snapshots.sh` exports all five in both appearances. Each shows how its replay ended, so the pictures of a Worker that is paused, or draining with work still running, come from `--controls-fixture working|paused|draining`, which takes the controls at one step inside the same replays.
