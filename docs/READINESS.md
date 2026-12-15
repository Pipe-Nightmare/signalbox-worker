# Read-only readiness integration (S-04)

The Worker reports actual observations through shared contracts and reads the default backend's lease producer. With no enrollment identity it still reports new work blocked, which is intended.

S-04 landed on 2026-12-08. It consumes Core exactly `456a8f3d6ce4b8642cd727480ecd449ce5ef2e1d` through `https://github.com/Pipe-Nightmare/signalbox-core.git`. The authoritative read-only producer is pinned to claude-config `9ce89dc892f865b2c068b54a815b33e01c944a1f` (`scripts/simulator-lease.py`, SHA-256 `94532e4f67565fb6210b1248b28c421ec40f3f1e531a6abdff20c9a3a5e166d2`). D-04 moved it from `a323e52` after `observe_resources` was confirmed byte-identical between the two revisions and both producers returned the same worker observation apart from timestamps and the digest. The pin is exact: any later change to that script makes the Worker report lease observation unavailable until a reviewed re-pin. On the Studio the default export then read the producer, with lease, inventory, capacity and process sources all available and zero occupied, and still reported new work blocked and occupancy unknown because production supplies no enrollment identity. The earlier candidate receipts are historical evidence. The current pin, which admission shares, is in [admission](ADMISSION.md#what-decides) (S-43).

## Actual observation and provenance

`NativeHostReadinessObserver` reads the developer directory selected by a fixed bounded `/usr/bin/xcode-select -p` query, that Xcode's and its SDKs' metadata, verifier content hash, OS/architecture, storage, native power, memory pressure and console-user identity. A fixed bounded `/usr/bin/xcrun simctl list runtimes --json` query supplies available runtime identifiers, exact builds and supported model identifiers, including modern cryptex runtimes. Every such query, and the lease observation's, is killed and fails after 25 seconds (`ReadOnlyProbe.deadline`), so one that never returns cannot stop later observations. It does not boot or prepare a simulator. Malformed/missing runtime data stays incomplete; a successful empty inventory is distinct from failed discovery. Injected filesystem roots remain permanent immutable test seams.

`AuthoritativeLeaseObserver` calls only the versioned `verification-fleet.py --mode worker` producer and verifies the mature backend source digest before invoking it. It validates schema 1, kind `worker_resource_observation`, API 1, producer digest and caller-owned sequence. Source statuses map conservatively to Core source status and canonical lease/blocker values. The mature producer owns occupancy interpretation, including unmanaged/transitional simulators; Swift neither parses lease-state files nor substitutes policy. Even observed availability grants no admission. A failed read retains the original last-good source timestamp and occupied lower bound while withdrawing availability. Local XPC/export records retain source statuses and blockers separately from canonical network values.

The default root is the active private `~/.claude` checkout. No private script is copied into this public repository.

### Enrolled service observations (S-28)

The service alone reads [local execution enrolment](INSTALLATION.md#local-execution-enrolment-s-28)
on each observation, using the same private file checks as admission. It compares
the exact platform UUID from `ioreg` with the enrolled machine and reads the
current `kern.bootsessionuuid` through bounded local probes. Only a matching
record and two valid UUIDs supply `--machine-id` and `--boot-id` to the pinned
producer. The backend continues to use its own `kern.boottime` text for claim
ownership. The hello and report source still share the generated installation
identity. Neither that identity nor pairing can authorise a local observation.
The app's standalone diagnostic with a selectable tooling root receives neither
local UUID.

Changing or losing the identity clears the last good count before the next
producer call. A replay for another boot or a missing record reports unknown
occupancy and blocks new work. A failed observation under unchanged identity
retains the last known lower bound and its original age. Only a verified current
observation can report a free slot. Nothing here starts a reservation.

The app-hosted `ReadinessTests.enrolledOccupancyFollowsTheCurrentHostAndBootOnly`
replay uses one observer and service. A private scratch record gives one occupied
place and a capacity blocker. After the boot changes, a failed probe and a reply
naming the old boot each yield unknown occupancy. Removing the record leaves
lease observation unavailable. Actual host enrolment and acceptance are pending.

## Shared context, publication and recovery

The collector assesses Core `ReadinessRequirements` supplied by the authenticated controller: complete architecture, SDK, Xcode version/build, verifier/protocol, runtime identifier/build/model, work kind and explicit storage requirement. There is no production default disk threshold. Unknown or cleared context blocks. The synthetic fixture values are visibly labelled and never installed as production requirements.

The existing pinned outbound controller transport explicitly encodes protocol 1.1 `readinessSnapshot` frames, containing the canonical Core report and ordered full work/resource event. Authenticated `readinessContext` messages must name this exact source. Snapshot requests must also match; the Worker replies with a new full event and the request UUID in `inReplyTo`, without sending a duplicate unsolicited event at the same sequence. A context or snapshot request is answered at once from the last observation, judged against the helper's state at that moment, and never waits for an observation that is still out (B-14); only a helper that has never observed waits for its first. The permanent authenticated controller fixture exercises these actual encode/decode/handler/write paths and the Core receiver, including replay rejection and receipt-clock age. A separate bulk stream cannot block the control frame. Admission, execution, pause/drain and cancellation remain outside this slice and rejected by the pairing vocabulary.

The helper owns the publisher and increments its sequence for ten-second heartbeats and significant native changes. Reports keep that pace while an observation is out: a clock of the helper's own looks every second and, while one is out, publishes the last observation judged against the helper's state now whenever the ten-second heartbeat is due, so the Studio, which calls a report stale 30 seconds after it arrived, never waits for an observation (B-15; on the enrolled MacBook one took 26 seconds). Its lease observation keeps its own age, and the next observation replaces it as soon as it lands. Contact on the link is separate from reports: while it is up, the link sends its own `heartbeat` frame on the control lane every ten seconds from a task of its own, so no observation, probe, lease exchange or frame handler can hold it up. The Studio lets a link go after 30 seconds without a frame, and one observation can take longer than that (B-14). A heartbeat that cannot be sent closes both lanes and the link redials. Restart changes generation. Report and work are one canonical snapshot. Native receipt wrappers delegate acceptance/recovery to Core; partial, unreadable, reordered and restarted data retain known work and original age. Local polling never refreshes an unchanged sequence. Controller contact is measured independently from authenticated receipts, not the native observation clock. Lost/revoked controller context is cleared; a persistence failure during revocation cannot retain the trusted requirement context. Battery preference is explicit and retained; unknown power never becomes consent.

The observers start child processes and wait for them, so the helper runs them on its own serial queue and never on its main thread, which every reply to the menu needs. One observation is out at a time. A menu request that arrives while it runs waits for that one and is answered from the helper's state when it lands, so the facts in a reply were gathered by an observation that finished after the request arrived. The menu's five-second poll is answered with the last publication without waiting; its sequence shows whether anything is new. When the controller is lost, revoked or replaced, its requirements are cleared at once and the report that follows is published without holding the pairing reply; admission is judged from the last observation against the helper's state at that moment, so a cleared context, a battery preference or sleep blocks new work immediately. None of this has been timed on a real paired host.

The production Control counterpart, real two-host authentication/source binding and complete target-MacBook inventory are separate host acceptance. This implementation supplies the actual Worker frame and handler, tested through permanent fixtures; it does not claim paired-host readiness or a healthy-host freshness bound.

## Native output

After the canonical native gate, use a new absolute PNG/JSON path:

```sh
SIGNALBOX_WORKER_ARENA="$HOME/Build.noindex/DerivedData/adhoc/signalbox-worker-s04-resume1" ./tools/run-worker.sh --built --readiness-fixture power-loss --capture "$HOME/BuildDrive/evidence/new-power.png" --state "$HOME/BuildDrive/evidence/new-power.json"
SIGNALBOX_WORKER_ARENA="$HOME/Build.noindex/DerivedData/adhoc/signalbox-worker-s04-resume1" ./tools/run-worker.sh --built --readiness-observation local --capture "$HOME/BuildDrive/evidence/new-local.png" --state "$HOME/BuildDrive/evidence/new-local.json"
```

For development against the exact landed owned tooling checkout, local observation alone accepts `--readiness-tool-root /absolute/owned/tooling/root`. This explicit seam does not activate the default backend. It is refused outside local observation. Default/injected output must remain separately labelled in evidence.

Fixture names are `capabilities`, `power-loss`, `missing-runtime`, `stale`, `unavailable`, `lease-unknown`. All use the actual SwiftUI composition rendered through offscreen NSHostingView. Both appearances and `en|es|de|fr|ja` are supported. Execution remains disabled; work titles and exact identifiers remain verbatim. No pointer-driving UI, real peer approval, service replacement or simulator acquisition occurs during capture.

## Serial W0 integration and continuation

The parent granted the sole worker W1 and serial W0 integration on the original branch, first at `e0847aa`, then at rebased candidate `25a79f2` on migration `08fa3b6`. Changes cover observer/publisher/fixture/view, app and helper composition, exact pins, PairingStore vocabulary and ControllerConnection callbacks, native receipt wrapper names, compiled catalogue and hosted tests. S-01 host-only package linkage and S-03 native renderer are preserved. No security/signing/team/entitlement, installed service or global storage setting changes.

The continuation receipt records the new actual gate, app-only coverage and inspected native evidence. The default backend export was produced on 2026-12-08 after the D-04 re-pin, and the slice is struck. Real-unit/whole-gate/lifecycle/simulator-UI/visual first-look/target-host acceptance remain separately pending in their owning slices. S-05 consumes the owning admission contract through the pinned backend's worker-service operation, documented in [ADMISSION.md](ADMISSION.md); observed free capacity is never that contract.

## S-31 lease update

The current [admission pin](ADMISSION.md#what-decides) supersedes the S-04 pin.
The read-only function was byte-identical. The two schema 1, API 1 producers agreed
on idle, held, stranded and incomplete fixtures after excluding the source digest.
An older default checkout still reports the observation unavailable. An explicit
tool root affects only that local observation and never activates admission.
