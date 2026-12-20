# Worker fencing and recovery

An attempt may run only while the paired Studio keeps authorising it. When that stops,
the attempt is fenced: its own test process is stopped, whatever it reports afterwards is
not a result, and the simulator place it held comes back only when its cleanup is
confirmed.

The signed helper now owns recovery and receives paired controller messages.
Tests use recorded controller streams, lease transcripts and harmless local processes.
Ordering and execution remain disabled. See [acceptance](ACCEPTANCE.md) for the
separate live checks.

## Service startup and paired authority

The service locks its private journal in the [owned storage](INSTALLATION.md)
directory before admitting work. On restart it restores the last controller,
fences unfinished attempts and checks earlier claims through the same pinned
backend used for admission. A missing storage root, unreadable record, unconfirmed
cleanup or recorded pause blocks new work. A first installation waits for the
authenticated controller to identify itself before creating a record.
An empty journal allows protocol 1.2 reservations, which cannot start an attempt.
Once an epoch is recorded, a different epoch must present before acquiring or polling.

One protocol 1.3 presentation on the authenticated control stream identifies
the controller for both product transfer and attempt authority. Reconnecting
changes the presentation identifier. The supervisor retains Core’s highest
accepted renewal sequence per attempt across connections in that epoch.
A successful renewal writes its sequence before extending the in-memory deadline.
The sequence on disk is evidence only. Restart never reinstates a deadline.
A matching invalidation immediately withholds the attempt's result and records
the fence. No control message orders tests or permits a remote process operation.

## What decides

Core's attempt authority decides, and the Worker never improves on it:

- an attempt nobody renewed for ninety seconds has expired, at the first look after the
  ninety seconds and not before;
- an attempt the controller replaced or cancelled is no longer current;
- a newer instance of the same controller ends every attempt the older one authorised;
- a result is the attempt's own only if it was reported while Core still held the
  attempt as current. A late success, a repeated success and a repeated order change
  nothing;
- a Worker whose cleanup nobody confirmed takes no new work.

The Worker adds the facts Core cannot know: what time it is, whether a process is still
there, and whether the lease backend confirmed a release.

## Pieces

| Piece | What it owns |
|---|---|
| `AuthoritySupervisor.swift` | Core's attempt authority over time: one clock, the reason an attempt ended, and reconciling what an earlier attempt left. |
| `RecoveryJournal.swift` | The one private file that outlives the service. |
| `LifetimeLock.swift` | One owner's exclusive hold on a file, freed the moment that owner goes. The artifact cache holds its root with the same piece. |
| `OwnedProcessRunner.swift` (`OwnedProcessInspector`) | Whether a recorded process is still the recorded one, and stopping its group only while it is. |
| `PartitionExecutor.swift` | Asks the supervisor instead of holding the authority itself, and supplies the simulator stop, the release and the package reference when reconciling. |
| `ReceiptUploader.swift` | Withholds a fenced attempt's receipt, and keeps its outbox in the journal. |

## Why an attempt is fenced

| Reason | What happened |
|---|---|
| Authorization expired | Ninety seconds passed without a renewal. |
| Attempt replaced by the Studio | The controller cancelled it or gave its partition to another attempt. |
| Studio restarted | The controller presented itself as a newer instance. |
| Worker service restarted | This service stopped while the attempt was running. |
| Clock went backwards | The clock that measures the authorization went back. |
| Stopped on this Mac | Someone at this Mac asked for the current work to stop ([pause, drain and stop](DRAIN.md)). |

A lost connection alone is not a reason. An attempt whose controller goes quiet has the
rest of its ninety seconds, and then expires.

## Time

Authorization is measured on one clock that keeps counting while this Mac sleeps, so a
sleep longer than the authorization ends it at the first look afterwards. The wall
clock is never consulted, so changing the date does nothing.

A clock that reads earlier than a time Core has already seen cannot say how much
authorization is left, so whatever is running is fenced. Time then carries on from the
latest time Core saw, and an attempt taken afterwards has its own ninety seconds.

## When an attempt is fenced mid-run

The execution adapter asks the owner whether its attempt is still current. When the
answer is no, the adapter stops the test process group it started, and only that, and
then finishes exactly as it would have: the owner stops the one simulator the attempt
reserved, the lease backend confirms the release, and the adapter returns a record.

- The record is read as usual and is never a pass. A failure it observed stays in the
  report, but Core records the attempt as inconclusive, because it ended without
  authority.
- The evidence the run left is not touched. The only file added is the simulator stop's
  own log.
- The report says the attempt was fenced and why, and that its result cannot count
  toward a gate.

When the adapter cannot confirm its process group is gone, nothing is stopped and
nothing is released: the simulator stays reserved, the package stays referenced, and
Core refuses this Worker new work.

## Receipts

- A receipt from a fenced attempt is withheld. It is never offered to the Studio as that
  attempt's result, the Studio is not contacted, and the evidence stays on this Mac. The
  outbox records it as withheld, with the reason.
- A receipt from an attempt this Worker never finished is withheld too.
- A receipt reported while its attempt was current stays valid after the Studio
  restarts or the service restarts.
- The outbox is kept in the journal with each receipt's own bytes. After a restart,
  whatever the Studio is not known to hold is sent again from those bytes. Nothing is
  collected again and no attempt is run again. An upload that was under way when the
  service stopped is treated as not arrived.
- A kept receipt whose bytes no longer hash to its name is not sent.
- One receipt per attempt still holds across a restart: a second, different receipt is
  refused and the first stays.

## The journal

One file, `recovery.json`, in one private directory, replaced whole on every change and
written before the change takes effect. It holds, for every attempt taken: its identity,
the service process Core assigned it to, its reservation and simulator, its package's
manifest hash, the processes its runner said it started, how it ended and why, whether
its cleanup was confirmed, and what became of its reservation. It also holds the outbox,
and whether new work is paused or the service is stopping after its current work. A
journal without that entry reads as taking work.

It holds no path on this Mac and never the lease backend's token.

"Written" means it survives a power loss. Each change goes to a new private file that
is flushed out of the drive's own cache (`F_FULLFSYNC`, or `fsync` where the file system
refuses that), renamed over `recovery.json`, and then the directory is flushed so the
rename survives too. A kept receipt and the owner records are written the same way
(`DurableFile`, B-38). If any flush fails the change counts as not written. Before the
rename the old journal is left as it was; a failed flush of the directory comes after
it, so the new file may already be in place, but nothing acts on it. This order is
checked by recording the calls a write makes. No power loss has been tested.

An exclusive lock on the directory, held for the service's lifetime, means two lifetimes
can never share a journal, and a new lifetime that gets the lock knows the earlier one
is gone.

The lock is let go before its descriptor is closed, and the descriptor is opened so
that a child process never gets a copy of it (`O_CLOFORK`). Both matter for the same
reason: a child being started holds, for a moment, a copy of everything its parent has
open, and a whole-file lock lasts until every copy is closed. Before this, a journal
closed while another thread was starting a child could be refused to its next owner as
still held, when nobody held it. Letting go first frees the lock whoever has a copy,
on every macOS. Close-on-fork covers a service that ends without letting go; it is a
public flag from the macOS 27 SDK and the kernel's own bit before that, so on an older
macOS nothing relies on it, and a service restarted in the instant its last run was
starting a child could, there, be refused once.

The journal fails closed. New work is refused, and the reason shown, when:

- the file is not a private, single-name regular file of this user, or is not a journal
  this version wrote;
- its history is one Core would not have allowed, names an attempt of another Mac, or
  was written for another controller or a later instance than the one presented;
- a change could not be written. The order is refused before anything is started,
  stopped, released or referenced;
- it already holds 4,096 attempts. A full journal still records the end of what it holds.

Nothing is removed from the journal and nothing rewrites an unreadable one.

## When recovery cannot start

The service opens its journal once, when it starts. If that fails it runs with no
recovery at all: it takes no work (the Studio is told "Worker recovery unavailable"),
fences and reconciles nothing, and does not try again until it is restarted. The menu
shows **Service problem**, then **Recovery could not start** and one of these reasons
(B-37):

| The menu says | What it means | What to do |
|---|---|---|
| The recovery record's folder is missing, or is not private to this user. | `~/BuildDrive`, or `SignalboxWorker/journal` in it, is missing, linked, not this user's, open to others, or a `journal` folder the service did not make (it marks its own). | Make `~/BuildDrive/SignalboxWorker` this user's own folder with no access for others, then restart the service. |
| Another copy of the Worker service holds the recovery record. | Another lifetime of the service holds the journal's lock. | Log out and back in, or restart the Mac, so one copy starts alone. |
| The recovery record is there but cannot be read: it is damaged or was written by another version. | `recovery.json` is not a private, single-name regular file of this user, or is not a journal this version wrote. | It does not clear by itself. Set it aside and start fresh, below. |
| The service did not give a reason this menu knows. | Anything else, such as a reason from a newer service build than this menu. | Restart the service. If it stays, check the folder as in the first row. |

To restart the service, log out and back in, or run
`launchctl kickstart -k "gui/$(id -u)/com.signalbox.worker.service"`, which ends the
running service and starts it again. A service with no recovery runs no attempt, but
an artifact transfer in progress would be cut off.

The app never moves, deletes or rewrites the journal.

### Setting an unreadable journal aside

Do this only when the menu says the record cannot be read. The journal is the folder
`~/BuildDrive/SignalboxWorker/journal`. It holds `recovery.json`, its lock file
`recovery.lock`, and one `receipt-<hash>.json` for each receipt kept for the Studio.
Move the whole folder, so that the receipts stay with the record that lists them, and
keep it:

```sh
mv ~/BuildDrive/SignalboxWorker/journal ~/BuildDrive/SignalboxWorker/journal-set-aside-$(date +%Y%m%d-%H%M%S)
```

A service whose journal could not be read no longer holds its lock, so the move is safe
while it runs. Then restart the service. It makes a new, empty private `journal` folder
and starts as a first installation does: it waits for the paired Studio to identify
itself before it writes a record. Nothing reads the folder you moved.

Starting fresh gives up everything the old journal held:

- **Attempts it recorded are no longer fenced or reconciled.** They are not rebuilt into
  Core's authority, so none is marked **Worker service restarted**. Their recorded test
  processes are not looked up or stopped. No release is asked of the lease backend for
  their reservations, so a reservation an earlier lifetime held is left to the backend
  alone. Their packages are not referenced again for them in the cache.
- **Repeats are not recognised.** The new journal knows none of those attempts, so it
  cannot refuse a repeated order or a second receipt for one of them as a repeat.
- **Unsent receipts are not sent.** Kept receipts the Studio was not known to hold stay
  in the moved folder and are never offered again. The evidence they describe stays
  where it was.
- **A pause or stop is forgotten.** If new work was paused, or the service was stopping
  after its current work, the fresh service takes work again.

Check these by hand before the Mac takes work again:

1. No test process from an earlier attempt is still running for this user, for example
   an `xcodebuild` started by the service (Activity Monitor, or `pgrep -lf xcodebuild`).
2. No simulator is still booted for an earlier attempt (`xcrun simctl list devices booted`).
3. The menu's simulator place reads **Free**. If it reads **Held** with no work in hand,
   the lease backend still holds a reservation, an earlier attempt's or local use, and
   its owner has to clear it there; this Worker no longer will.
4. The Studio holds every receipt in the moved folder that it should. Anything it lacks
   will not arrive from this Mac.
5. If new work should stay paused, pause it again from the menu.

## After a restart

Starting again rebuilds Core's authority from the journal at one instant. Durations are
not carried over: every attempt either ended before the restart, with its outcome
journaled, or ends now as **Worker service restarted**. A restart never extends an
authorization, and starting again runs nothing and stops nothing by itself.

Reconciling then settles each attempt whose cleanup is unconfirmed, before any new
work:

1. Its package is referenced again, so cache cleanup leaves it alone.
2. Each recorded process is looked up. It is stopped only if the kernel still gives it
   the recorded start time, it belongs to this user, it leads its own process group, and
   that group is not the one this service runs in. Its group is asked to stop and then
   killed, with the identity checked again before each signal.
3. Only after every recorded process is confirmed gone can the owner request a release.
   The original service uses its token. A later service on the same boot checks that
   the private journal still matches, then sends the attempt ID, simulator ID, earlier
   backend owner and SHA-256 of the original token to the backend's `reconcile`
   operation. These facts were saved with the full binding before execution.
   The new service never tries to shut down the earlier service's simulator.
   The backend checks the earlier owner's death, exact grant, shutdown and queue.
   Only a `reconciled` reply for this simulator from the current backend counts.
   If that reply was lost, retry the same request before taking new work.
4. Cleanup is confirmed to Core only after both. Otherwise the Worker stays unavailable.

What is never done:

- a process whose number was reused is a stranger: it is not signalled, and the recorded
  process is not called gone;
- a process that does not lead its own group, another user's process, the kernel,
  launchd and this service are never signalled;
- a process recorded before this Mac itself restarted is not looked up at all;
- an attempt that recorded no process gives nothing to confirm while its owner may still
  be running it, so its cleanup is not confirmed by the service that owns it. Once that
  owner is gone (an earlier boot, or its recorded process number now names no process
  or another one), the adapter it started went with it, and the attempt is settled like
  any other: the earlier claim goes through the backend's `reconcile` above (B-21). An
  owner the kernel cannot read is not called gone;
- nothing is found by name.

## Limits

- A legacy journal without the grant fingerprint cannot recover a stranded claim.
  Missing evidence, a reused process number or uncertain shutdown keeps capacity
  unavailable.
- The pinned adapter reports its group before launch through
  [the owner dialogue](EXECUTION.md#during-a-run). If its leader disappeared but
  descendants remain, the Worker signals nothing and keeps the reservation.
  An interrupted dialogue with no recorded process still needs owner review.
- A fenced attempt's Core record after a restart reads as invalidated, whatever the
  original reason; the journal keeps the reason.
- Pause, drain and stop are in [their own guide](DRAIN.md). A service that is stopping
  after its current work gives back what no attempt began before it stops, so that it
  leaves no reservation for the next lifetime to be blocked by.

## Fixtures

`tools/run-worker.sh --built --recovery-fixture <name> --recovery-scratch <existing owned
directory> --capture <new png> --state <new json>` replays one way of losing authority
through the real executor, supervisor, journal, collector and uploader, with recorded
stand-ins for the adapter, the lease backend, this Mac's processes and the Studio. It
stops no process, runs no test and contacts no Studio, and says so in what it exports
(`processSignalled: false`, `xcodeInvoked: false`, `studioContacted: false`).

| Name | Shows |
|---|---|
| `disconnect` | The controller goes quiet for ninety-one seconds: fenced as expired, the owned group stopped, the place released, the receipt withheld. |
| `late-success` | The attempt is replaced just before it returns a pass: not a pass, receipt withheld, the Studio never opened. |
| `restart` | A failing attempt's upload is interrupted by a restart: delivered afterwards from its kept bytes, and the next generation refused. |
| `restart-running` | The service restarts while the tests run: fenced as restarted, the recorded process stopped, the place still unavailable. |
| `quarantined` | The test process will not leave: nothing released, the next order refused. |

`tools/export-worker-snapshots.sh` exports all five in both appearances.
