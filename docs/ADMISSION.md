# Worker simulator admission

The Worker asks one machine-local authority before any job may use the laptop's single
simulator, and never reports a reservation that authority did not grant.

Construction only. No test is launched, no simulator is booted, stopped or cleaned, and
no real host has been observed. Execution stays disabled; see
[acceptance](ACCEPTANCE.md) for what is still owed.

## What decides

The decision belongs to the private lease script in `claude-config`, pinned by exact
digest (D-04): `scripts/simulator-lease.py`, SHA-256
`396a97357bdc76ff6f2f56679d20184d7fd20ad82319a5c02352df46ea5f140d`, revision
`8980eb8986f345fbf4f10a272e82b7bc41b8f12e` (B-29: a poll for a claim the service already holds is
answered from its own record, without CoreSimulator; every recorded exchange answers as the previous
`a19e7211…` did). Its `worker-service` operation is the only
one the Worker starts, and readiness reads its `observe_resources` through the same pin. That script owns the one-simulator policy, the queue order, the
unmanaged-simulator and stale-inventory checks, the exclusive per-machine supervisor
lock and the ownership checks on release. The Worker reimplements none of them.

The wire contract is Core's admission vocabulary at protocol 1.2, pinned at Core
`d56f1ca8e8930656581c3bac222c9e1b3608d4fd`. The Worker advertises protocol 1.2 and
accepts `admissionRequest` only from the pinned, authenticated controller.

### The S-43 re-pin

The pin moved on 2026-12-15 from `143ad3fa…` (revision `9975a357`) to the script installed
on the MacBook, whose `~/.claude` was at `6067886` with the same bytes as `origin/master`
`53fd9f7`. The only change between the two is claude-config S-56, extra simulator places
under one lease. A Worker host runs `simulator_slots=1`, where the script accepts an extra
count only of zero, and a Worker reservation carrying one makes the observation invalid. The
observation's schema, API and fields are unchanged; it can name two new blockers, `testing
inventory unavailable` and `invalid simulator reservation or inventory`, and either one
makes the observation incomplete, which the Worker already reads as lease unavailable.
The Worker producer `verification_fleet/worker.py` and its `snapshot.py` are byte-identical
at both revisions. The recorder replayed every admission and recovery step through both
scripts and got the same answers, and `lease-producers.json` keeps both scripts'
observations of the same enrolled inputs for the hosted tests.

## Pieces

| File | Role |
|---|---|
| `Services/WorkerService/LeaseAdapter.swift` | Backend request lines, strict reply decoding, trusted enrollment and the one owned child process. |
| `Services/WorkerService/AdmissionCoordinator.swift` | The serial journal that turns Core requests into backend exchanges and Core responses; `AdmissionService` routes authenticated controller frames to it. |
| `Services/WorkerService/AdmissionFixture.swift` | App-only strict replay of recorded backend transcripts. Not compiled into the helper. |
| `Apps/Worker/AdmissionView.swift` | Native view and headless capture of a replayed journal. |
| `tools/record-admission-fixtures.py` | Records the transcripts from the pinned script. |

## Rules the Worker enforces

- **One owner.** One coordinator per service process serialises every request; one
  backend child is started on first use and is not restarted after a failure, with one
  exception (B-28): to release the grant of the attempt that was running when it failed,
  a new child is started, the old one having been stopped and waited for, and it must
  answer `reconciled` for exactly that grant before it replaces the old one; any other
  answer leaves the coordinator fenced. The child's error output is appended to
  `~/Library/Logs/SignalboxWorker/lease-backend.log` (restarted past 1 MB). The
  backend's own supervisor lock makes a second service on the same Mac fail closed.
  Each request is answered by exactly one line; a line the backend writes at any other
  time is refused before the next request and counts as a failure.
- **Same ticket while waiting.** The ticket a controller sees is a Worker-made opaque
  handle, created once per reservation and unchanged across waiting, reserved, held and
  finished states. The backend's private token never leaves the service.
- **One reservation.** A reply that would give a second reservation while one is held
  is not reported; the backend is fenced (closed for this service lifetime) and the
  reply becomes `unknown`.
- **Unknown blocks.** With no readiness report, or with any readiness blocker other
  than "capacity occupied", acquire and poll answer `blocked` without asking the
  backend. Cancel and release are never blocked by readiness. Occupied capacity is the
  backend's question, which is how a request waits behind an unmanaged simulator.
- **Ownership.** The first reply pins the backend's machine, user, boot session,
  process and process start; a later reply from any other owner fences the backend.
  Release and cancel need the exact ticket for the exact reservation. A release whose
  simulator shutdown the backend cannot confirm stays held, not freed.
- **Nothing borrowed.** The child runs `/usr/bin/python3 -B <script> worker-service
  --enrollment <file>` with only `PATH`, `LC_ALL`, `PYTHONDONTWRITEBYTECODE` and `HOME`.
  No compilation slot, Studio simulator place, frontend PID or capacity override can be
  named, and clients can request only `acquire`, `poll`, `cancel` and `release`.
  The local supervisor alone can request [reconciliation](RECOVERY.md#after-a-restart).
- **Bounded.** Request lines are under 4096 bytes, replies under 65,536; the journal
  holds 64 reservations and only finished ones leave it. Diagnostics are inert text
  with paths withheld.
- **Service hold.** A reserved or held reservation keeps the per-user service from an
  idle stop. A stopping service refuses new requests.
- **Pause and drain.** A paused or stopping Worker adds its own reason, **Paused** or
  **Draining**, to the readiness blockers, so a request is answered `blocked` the same
  way. A stopping Worker also withdraws its own waiting tickets (`withdraw`), each only
  when the backend answers `cancelled`. See [pause, drain and stop](DRAIN.md).

## Production state

Admission needs `~/Library/Application Support/Signalbox/worker-enrollment.json`: a
regular file owned by the user, not readable by group or other, at most 4096 bytes, not
reached through a link, naming this user and the `worker-one-simulator-v1` context.
The service writes it, with the adapter's two records, when its owner runs `--service enrol`
([owner setup](INSTALLATION.md#owner-setup-s-44), S-44); no real Mac has been enrolled. Without it, or with a script whose digest differs
from the pin, the backend cannot start and every request answers `unknown` with
"Admission backend unavailable". That is intended until host enrolment is accepted.

The live service menu does not show the journal yet: `AdmissionView` renders fixture
replays only, and the helper's snapshot is not carried over local XPC.

There is no local (same-Mac) request route. No native owner yet vouches for a local run,
so only the paired controller can ask. Local jobs made through the lease script itself
share the same backend and capacity.

## Fixtures

`Resources/Fixtures/admission-{competing,unknown,cancelled}.json` are transcripts
recorded from the pinned script with injected host, process, simulator inventory, clock
and token providers, in an isolated lease root. Replay hands back a recorded reply only
for the exact next recorded request, and refuses a transcript whose digest or revision
differs from the pin.

After a reviewed re-pin, re-record and commit them. Export both revisions with
`git archive <revision> scripts`, so the recording names exact bytes rather than a
working checkout:

```sh
python3 -B tools/record-admission-fixtures.py --scratch "$HOME/BuildDrive/scratch/signalbox-worker-admission" \
  --tool-root <selected export> --compare-tool-root <previous export> --compare-revision <previous revision>
```

With `--compare-tool-root` the recorder stops if the previous script answers any admission
or recovery step differently, and writes the test-only `Resources/Fixtures/lease-producers.json`:
both producers' observations of an idle, an occupied, an expired and an abandoned
enrolled host. `ReadinessTests` checks they match apart from the digest and that only the
selected one is read. Without it the recorder writes the admission fixtures alone.
The recorder also writes the test-only `Resources/Fixtures/recovery.json`. It starts
two backend owners in turn over the same isolated state. Both recordings keep the
next job blocked until shutdown. Repeating the confirmed request returns the same
receipt without replacing the state file. With a live neighbouring ticket the next
job waits second, otherwise it receives the place.

The recorder refuses a script whose digest differs from the Worker's pin and writes
nothing into the tooling checkout.

## Native output

After the canonical gate, with a new absolute PNG/JSON path:

```sh
SIGNALBOX_WORKER_ARENA="<gate arena>" ./tools/run-worker.sh --built --admission-fixture competing --capture "$HOME/BuildDrive/evidence/new-admission.png" --state "$HOME/BuildDrive/evidence/new-admission.json"
```

Fixture names are `competing`, `unknown` and `cancelled`; both appearances and
`en|es|de|fr|ja` are supported. The JSON records every exchange, the journal, the most
reservations held at once and `executionEnabled: false`.
