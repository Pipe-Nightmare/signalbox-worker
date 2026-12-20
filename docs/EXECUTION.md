# Worker unit execution

The Worker decides whether one ordered unit partition may run, hands it to the verifier's
execution adapter once, and reports the tests that ran and where the raw result lies.

Construction only. No Xcode test has been started by this product. The adapter is bound
as a pinned child process, exercised only with recorded dialogues and a stand-in child;
the real adapter has never been started by the Worker, and no host has been prepared for it.
Since S-45 the installed service runs an order only under its owner's own local
[unit permission](#unit-permission); none has been installed on a real Mac. See
[acceptance](ACCEPTANCE.md) for what is still owed.

## What decides

The test run itself belongs to the verifier's execution adapter in `claude-config`
(`scripts/PreparedArtifacts`, `UnitExecutor`, contract `UNIT-EXECUTION.md`), reached
through its command-line front, pinned by exact digest (D-05; [the pinned adapter
child](#the-pinned-adapter-child)). It owns the fixed `xcodebuild …
test-without-building` invocation, the test process group and the result extraction.
The Worker holds no command, argument list, test filter or build step, and nothing in it
can make one.

Attempt identity and currency belong to Core's attempt authority, pinned at Core
`21a52e517d7784c2c94d99c7d5a19e3242cf0b11`. Eligibility at the remote location belongs to
Core's artifact policy. The simulator place belongs to the pinned lease backend
([admission](ADMISSION.md)).

What the Worker adds is the native owner around those three: the checks before a run, the
answers to the adapter's four owner questions, and a second reading of what comes back.

## Pieces

| File | Role |
|---|---|
| `Services/WorkerService/PartitionExecutor.swift` | The owner: order checks, Core authority, the adapter seam, the reading of a result and the report the menu shows. |
| `Services/WorkerService/UnitExecutorChild.swift` | The seam's production conformer: the pin, the one way the adapter is started, and the dialogue with it over its standard input and output. |
| `Services/WorkerService/OwnedProcessRunner.swift` | Runs one fixed command in its own process group with a bounded, kept log. Its only production command stops the one reserved simulator. |
| `Services/WorkerService/AdmissionCoordinator.swift` | `claim` and `finish`: the backend's current reply for a reservation, and giving it back after a run. |
| `Services/WorkerService/ExecutionFixture.swift` | App-only recorded stand-ins and replays through the real executor. Not compiled into the helper. |
| `Apps/Worker/AttemptDetailView.swift` | Native view and headless capture of one attempt. |

## The seam

`UnitRunning`, `UnitRunOwner`, `UnitRunAuthorization` and `UnitRunRecord` mirror the
adapter's public API one for one (`UnitExecutor.execute`, `UnitExecutionOwner`,
`UnitExecutionAuthorization`, `UnitExecutionResult`).

The production conformer is `UnitExecutorChild`. The adapter is private Swift, so this
public project does not link it: it starts the adapter's one pinned script as a child
process, as it already does the lease script ([DECISIONS.md](../DECISIONS.md) D-05,
ruled 2026-12-08). The project still builds alone.

## Authenticated unit orders

The service owns one pinned child, admission coordinator, cache and journal.
On the recorded route, Control presents its epoch (1.3), receives the exact
product acknowledgement (1.4), reserves a simulator (1.2) and sends a unit
order (1.5). A poll uses the original ticket. A beat before the order grants
no execution time. The legacy execute operation stays closed.

The order carries no repository. The owner's local [unit permission](#unit-permission)
must supply the whole-run envelope, repository, installation, simulator unit kind
and manifest digest independently, and is read again for every order. No setting,
network input or received frame enables the installed helper. Real use still requires
approved enrollment, matching tooling, a prepared engine and host acceptance.
Since S-44 the adapter is started only while this service is the owner its
[owner setup](INSTALLATION.md#owner-setup-s-44) records name: a missing or
foreign record is `ownerNotEnrolled`, and a replaced service binary is
`ownerChanged` until the owner runs `--service renew`.

The lane retains the most recently validated product and acknowledgement
only on its authenticated streams. A new offer replaces them. Core checks
the order against those values, the observed toolchain, the original
relocation proof and the local grant. The service keeps one Core receiver
per epoch and writes each accepted key with the attempt before the child
starts. A duplicate cannot start a second run, even after reconnect or restart.
Only the execution owner can give back its running reservation.

The executor uses the service process identity and owned arena and evidence
directories. The child dialogue runs off the control loop so the same journal
can renew or fence the running attempt. S-36 owns receipt return.

## Unit permission

Since S-45 an order runs only under one local permission that the owner installed on this Mac
through the signed client. It is the private provisioning contract that Control S-109 prepares for
the operator. The Worker never takes it from the Studio, and an order or a viewer cannot grant it.

```
"<app>" --service permit /absolute/path/request.json   # install, in place of any other
"<app>" --service permission                           # ready, consumed, expired or none
"<app>" --service revoke                               # remove, and fence the attempt it launched
```

The service checks the request, then writes its own private record:
`~/Library/Application Support/Signalbox/worker-unit-permission.json`. The record is mode 0600 and is
written whole or not at all. It sits beside the [owner setup](INSTALLATION.md#owner-setup-s-44)
records and is held to the same rules. A link, another user's file or anything that is not this
record is `unsafe` and left as it is. The reply names no path, digest, repository or run.

The request is one JSON object with exactly these members, and nothing else:

| Member | Meaning |
|---|---|
| `api` | `signalbox-worker-unit-permission-v1` |
| `grant` | UUID naming this permission, so a revocation names what it ends |
| `installation` | Core installation UUID: the `machine_id` of `worker-unit-execution.json` (S-44), which claude-config S-107 compares. Never the hardware UUID |
| `kind` | `simulatorUnit` |
| `manifestDigest` | The admitted product's manifest SHA-256, lowercase hexadecimal |
| `envelope` | Core's `RunEnvelope`, version 1: repository, run, candidate tree, plan, configuration, partition and attempt generation, all present |
| `notAfter` | ISO 8601 time. Later than now and no more than 24 hours ahead |

`permit` refuses `notEnrolled` unless this service is the enrolled execution owner, and `busy` while
an attempt runs. Any other installation, kind, an empty repository, a past time and a malformed request
are refused too. A new permission replaces an unspent one; the old one is then superseded.

For each order the service reads the record again and refuses before anything else. Each refusal
launches nothing and spends nothing:

| Refusal | When |
|---|---|
| `missing` | No permission is installed, or it was revoked |
| `consumed` | It was already spent on an order: one permission, one launch |
| `wrongWorker` | It names another installation |
| `wrongKind` | It or the order is not simulator unit work |
| `wrongRepository` | It names no repository |
| `expired` | Its time has passed |
| `wrongAttempt` | Another run, partition or attempt generation, including one superseded by a newer permission |
| `wrongTree` | Another candidate tree, plan or configuration |
| `wrongProduct` | Another manifest digest |

The order must then pass every existing check: the live admitted reservation, the
product acknowledgement and the receiver. The permission is spent, under the
order's key, just before the executor starts the attempt. It is given back only if
the executor refused before anything started. The envelope it carries is the one the
executor and adapter treat as trusted. A replay after a restart finds it spent and
the order's key already journaled, so nothing runs again. The journaled receipt
resumes as before.

`revoke` never waits. It removes the record. If an attempt is running under that
permission, it fences that attempt as an operator stop through the recovery journal
([pause, drain and stop](DRAIN.md)). The adapter then stops its own test process
group, and the reservation is released once. Revoking after an attempt has finished
changes nothing it reported: a failed test stays failed.

## The pinned adapter child

| | |
|---|---|
| File | `claude-config` `scripts/worker-unit-executor.py` |
| SHA-256 | `86b5ef67d0de9f4af084f33ca43cf075ef742b7251c151c32d1b8f44ac2ec0e4` |
| Revision | `1266f525ac03089b3f5751babb68ba95ff7216d3` |
| Contract | `verifier-unit-executor-v3`, in that repository's `scripts/PreparedArtifacts/README.md`, "Command-line front for a pinned child process" |

The reviewed 12-file closure at this revision has SHA-256
`04a387811e0b28473101556a4bc2512ff402643ea91ee89a3ae7a986ec5211a7`.
On 2026-12-20 (B-39) the pin moved from `9b10a65a…` (revision `8980eb8`, closure
`ef5bd1d1…`). Only `UnitExecutionHost.swift` changed in the closure. It now checks
the resolved BuildDrive and its volume. All seven recorded dialogues are byte-identical.
The pin previously moved on 2026-12-17 (B-29) from `6f032aeb…` (revision `9ac17a2`, closure
`c70fa34a…`), when `claude-config` B-124 made the adapter ask the lease one question at a time and,
while the test runs, only a full second after the last answer. Only `UnitExecution.swift` changed.
The Worker's 30 s limit on one lease answer (`LeaseChild.exchangeLimit`) is unchanged.
Before that it moved on 2026-12-16 (B-27) from `1c717b50…` (revision `ba00a55`, closure
`18afb292…`), when `claude-config` B-122 left a universal image's own path out of its load-command
fingerprint (the same Xcode under another folder name had fingerprinted differently) and let the
runtime rewrite leave the host's own `/usr/lib/libRPAC.dylib` entry as it is. Only `NativeProfile.swift`
changed.
Before that it moved on 2026-12-16 (B-26) from `cfe88b1e…` (revision `a1bea3a`, closure
`c9381306…`), when `claude-config` B-121 let the native profile match another Mac by identity
(Xcode version and build, runtime and build, macOS build, every file under each root unchanged)
instead of by folder path, and pointed the installed configuration's inserted main thread checker
at this Mac's matched runtime mount, recorded as `runtimeRewrite` in `invocation.json`.
`NativeProfile.swift`, `Export.swift` and `UnitExecution.swift` changed.
Before that it moved on 2026-12-16 (B-23) from `042d8ace…` (revision `78e66c1`, closure
`4c90a9c4…`), when `claude-config` B-119 made the adapter read this Worker's authority on
`CLOCK_MONOTONIC_RAW`, the clock `AuthoritySupervisor` stamps it with, instead of the uptime
clock that stops while a Mac sleeps: on the MacBook the two were 399,880 s apart and every
unit was refused "authority clock unavailable". Only `UnitExecution.swift` changed; the
recorded dialogues are byte-identical at both revisions.
Before that it moved on 2026-12-16 (B-17) from `da3a0431…` (revision `f37ab4f`, closure
`f9b5083b…`), when `claude-config` B-117 let the prepared-product check accept the
library search folder of any build configuration (Moon Cola builds `Testing`) and its
`PackageFrameworks` folder only when that is empty or absent. Only `Export.swift` and
`NativeProfile.swift` changed; the recorded dialogues are byte-identical at both
revisions, so their digests did not change.
Before that it moved on 2026-12-15 (B-16) from `9013b620…` (revision `9975a357`, closure
`2d17e6a1…`), when `claude-config` B-112 made the adapter's helper name the owner by the
kernel's absolute path for its process instead of `ps`, so that the installed service,
which launchd starts by a bundle-relative path, is accepted as the owner. The recorded
dialogues are byte-identical at both revisions, so their digests did not change.
That one script digest fixes the whole adapter: the script carries a table of the SHA-256 of
every file its engine is built from and every helper it runs, and refuses to serve when
one differs. **So a change to that script, or to any file its table names, is a new
digest and needs a reviewed re-pin here** (`UnitExecutorPin` in `UnitExecutorChild.swift`,
this table, and the recorded dialogues below), exactly as D-04 says of the lease script.
Until then the Worker refuses the changed script and execution is unavailable.

**Starting it.** `/usr/bin/python3 -B <tool root>/scripts/worker-unit-executor.py
worker-service`, with only `PATH`, `LC_ALL=C` and `HOME`, a pipe on standard input and
one on standard output, standard error discarded. The file's bytes are hashed first and
nothing is started for any other digest. The service process starts it directly, never
through a shell or a second helper, because the adapter takes its parent to be the owner
of the attempt.

**The dialogue.** One JSON object per line, in strict turns. `run` is one `execute` line
carrying the binding, this service's own process identity and the two roots. Each of the
four owner questions is one line from the adapter, answered by one line: the
authorization (Core's policy and snapshot as the owner left them, since Core's reducer
has no serialized form), the lease backend's reply line as text, the process record acknowledgement, or whether cleanup is
confirmed. An owner method that throws, and an answer the contract cannot carry (no
claim, a claim over 4,096 bytes or one that is not text, an answer over its bound), is
sent as a refusal. The run ends with the adapter's record or its own refusal.

The Worker reads as strictly as it writes. A line that is not exactly one of the
contract's messages, a member the contract or the pinned Core does not have, a line over
16,777,216 bytes, anything after a line's newline, anything waiting before the Worker
speaks, or no line within the Worker's own wait (ten minutes; the contract names none)
breaks the dialogue.

**Three ways it gives no result**, kept apart:

| | When | What follows |
|---|---|---|
| Unavailable | The script is absent or its bytes are not the pinned ones (the refusal names the digest found and the one expected), it cannot be started, or it leaves with exit 3 before writing anything: no engine prepared on this host, or a file its table names differs. | Nothing was started and no question was asked. Not a failed run: see below. The next order looks again, so a host prepared later needs no restart. |
| Refused | The adapter's own `refused` line. | The seam's thrown error. The dialogue is intact and the same process takes the next order. The check it named (`owner`, `roots`, `configuration`, `adapter` or `oversized`) and its path-free reason text are kept in the execution report (`adapterRefusal`, `adapterDetail`) and in the service status's `work` beside the refusal code, so `--service status` says which check refused (B-20). |
| Broken | Any break above, or the child leaving at any other time or with any other code. | Both pipes are closed and that child is never asked again; no second one is started for the life of the service, so two adapters never answer to one owner. |

A broken dialogue is ended by closing the pipes and never by a signal. The adapter stops
its own test process group when its owner leaves, and a signal would take that chance
away. One process serves any number of runs, one at a time.

**Unavailable is a state of the host.** When the runner reports that there was no adapter
and this owner's own record agrees that none of its questions was asked, the order is
refused as "Execution adapter unavailable". Core hears an attempt that gave no result and
left nothing to clean, so this Worker is not quarantined; the package is no longer
referenced. The attempt's generation is spent.
A runner that says "unavailable" after a question was asked is not believed, and the
attempt is treated as any other adapter failure.

**An attempt that ended before any test is given back and reported (B-24).** That is an
unavailable adapter as above, or the adapter's own `refused` line given before it asked to
record or to finish a test process. No test ran, so this owner does what the adapter's
finish would have done: it stops the one simulator the attempt reserved (logged as
`simulator-shutdown.log` in the attempt's evidence folder) and asks the lease backend to
release the reservation. Only the backend's own `released` counts as cleanup confirmed, and
the journal then reads `claim released, cleanup confirmed`. The service then sends its
controller one `attemptRefused` frame (Core B-04, minor 7) in place of evidence: the order,
the attempt, the refusal code, the adapter's check and its path-free reason, and whether
cleanup was confirmed, so the controller ends the attempt instead of renewing it until its
deadline. Before B-24 the reservation was left for a controller that was never told: on
2026-12-16 the MacBook's claim stayed held, cleanup unconfirmed, while Control renewed a
refused attempt 239 times.

**An attempt that ended after a test process was launched is settled and reported too
(B-28).** When the adapter's run comes back with its cleanup unconfirmed, the owner
reconciles the attempt in the same service life, exactly as a restart would: the recorded
processes must be gone (or still the recorded ones, and then stopped), the simulator is
stopped, and only the lease backend's own answer frees the place. If the backend that gave
the grant failed an exchange and was closed, a new backend child is started for this one
grant and must itself answer `reconciled`; it proves the old child is gone, that the grant
is the one it gave and that the simulator is shut down (see
[Admission](ADMISSION.md#rules-the-worker-enforces)). When no evidence will be offered (the
run threw, the result was one this Worker will not offer as evidence, or collection failed)
the controller is sent one `attemptRefused` frame with the refusal `inconclusive`, a
path-free detail (exit code, verdict, doubts) and whether cleanup was confirmed, so it ends
the attempt instead of renewing it. It is never a pass or a failure. Only an attempt whose
release could not be asked because the backend was closed is settled this way; a process
that will not leave or a simulator not confirmed down still waits for reconciliation. Each
refused owner question during a run is written to the unified log (subsystem
`com.signalbox.worker`, category `owner`) with the reservation's diagnostics, never into
the attempt's evidence, since the adapter stops the run on a refusal and keeps no reason. Before
B-28, on 2026-12-16 (pilot run `4ccd158b`), the backend failed during the app install, the
adapter stopped its run, the claim and place stayed held, and Control renewed the attempt
until the service was re-registered.

## Before a run

`execute` refuses, in this order, and starts nothing when it does:

1. The command's artifact is not the declared one, or is not in the cache.
2. The cached manifest no longer hashes to what was admitted.
3. The work is simulator UI, pointer UI or physical-device work. Unit only.
4. The paired selection is empty, residual, repeated, excluded or outside the pinned Target/Class format. The original local fixture route accepts only a whole residual partition.
5. The command, the run envelope, the declaration and the cached manifest disagree on
   run, partition, generation, candidate, plan, configuration, environment or seal.
6. This Worker's capabilities are unknown, or Core's policy refuses the manifest for the
   toolchain as it is now, always judged as a remote location.
7. There is no admitted simulator reservation for exactly this attempt on this machine.
8. An execution root is not a real, canonical, private directory of this user.
9. Another attempt is running.
10. Core's attempt authority refuses to assign or start it: a repeat, a generation that
    does not rise, a retry after a test result, another controller, a Worker whose
    earlier cleanup is unconfirmed, or a Worker that is paused or stopping after its
    current work ([pause, drain and stop](DRAIN.md)).

Pointer UI and physical-device packages are refused twice: the receiver never admits them
at a remote location, and the executor refuses one found in the cache anyway.

## During a run

The cached object is referenced, Core holds the attempt as running with this service
process as its owner, and the adapter is called once. It asks four things:

- **Is this still current?** Core's authority is advanced to now first. An attempt that
  was not renewed inside the authorization window (90 seconds) has expired and is never
  current again. The answer carries the admitted manifest, both digests and the cached
  package untouched. Remote execution carries the original admitted relocation evidence.
- **Is the simulator still reserved?** The lease backend is asked again and its own reply
  line is passed on, original token included. A reply that is no longer this reservation
  is no answer.
- **Record the group.** Before handing off the invocation, the adapter asks
  `recordProcess` once and waits up to 30 seconds. The Worker checks the complete
  binding, the service identity and boot, and the live group leader’s parent, user and
  kernel start time in microseconds. Neither the protocol child nor the service can be
  that leader. The supervisor checks the active assignment and writes the pair to its
  private journal before the reply echoes the binding, leader and `recorded: true`.
  A missing or failed journal and a mismatched process or binding deny launch.
  Malformed identity or a second report breaks the dialogue. Cleanup remains
  unconfirmed after interruption. See [recovery](RECOVERY.md).
- **Finish.** If the adapter cannot say the test process exited, nothing is stopped and
  nothing is released. If it can, the one reserved simulator is stopped by exact
  identifier and the reservation is given back; only the backend's own answer confirms
  the place is free.

A second order while one runs is refused and does not disturb what is shown.

## Reading what came back

The verifier's three outcomes are kept and never improved on.

| Shown | When |
|---|---|
| Tests passed | Exit 0 and every check below holds. |
| Tests failed | Exit 1, even beside missing collection or unconfirmed cleanup. A failed teardown is a failure. |
| Unable to verify | Anything else. |

A result is not taken as this attempt's, so neither its pass nor its failure counts, when
its receipt names another attempt, owner, manifest, candidate or environment; when its
selection is not the admitted bundles; when its result directory is not this attempt's
own directory beneath the evidence root; or when the adapter's invocation record is
missing or differs from the six fields the Worker expects. The simulator comes from
the reservation. The attempt owns the arena and result paths. The installed test plan
must be at the manifest path under that arena’s `Install/` directory. The configuration
and ordered suite list must match the admitted manifest exactly, including an empty
list for a whole residual run. The adapter owns discovery and checks the selected tests against the installed product.

A claimed pass also fails to stand when no test ran, when every test in an expected
bundle was skipped, when an expected bundle is missing or an unexpected one appears, when
collection was incomplete or named a test twice, when a failed test sits beside exit 0,
when the raw result bundle or the log is missing, when cleanup is unconfirmed, or when
Core no longer held the attempt as current at the end.

Core hears the same outcome. Cleanup is recorded as confirmed only when both the adapter
and this owner's own release say so; otherwise Core quarantines this Worker and refuses
its next order. The one exception is an adapter that was never there to ask
([unavailable](#the-pinned-adapter-child)).

## What is kept

Each attempt's records live in `<evidence root>/<reservation identity>`: the adapter's
`selection.json`, `invocation.json`, `test.log`, `test.xcresult` and `execution.json`,
plus this owner's `simulator-shutdown.log`. Nothing here deletes them. The report shows
the raw result and log relative to the evidence root; no absolute path leaves the
service.

When cleanup is unconfirmed the reservation stays held, the cached object stays
referenced and the evidence stays where it is. Nothing is assumed free.

## Limits

- Only authenticated renewals extend a running paired attempt.
  See [recovery](RECOVERY.md) for fencing and unconfirmed cleanup.
- Attempt authority is kept in the recovery journal when the owner is given one. Cache
  references are in memory only; reconciling references an unconfirmed attempt's
  package again.
- Collecting an attempt's evidence into a receipt and sending it are in [evidence](EVIDENCE.md). No receipt has gone to a
  real Studio.
- A verdict here is this Worker's observation of its own partition. It is never a gate,
  a landing or an acceptance.

## Fixtures

`tools/run-worker.sh --built --execution-fixture <name> --execution-scratch <existing
owned directory> --capture <new png> --state <new json>` replays one order through the
real cache, receiver, admission coordinator and executor, with a recorded runner in the
adapter's place and a stand-in lease backend. It starts no process and runs no test, and
says so in what it exports (`xcodeInvoked: false`, `executionEnabled: false`).

| Name | Shows |
|---|---|
| `passed` | Three passed and one skipped test, the reservation released, cleanup confirmed. |
| `failed` | One failed test and exit 1. |
| `inconclusive` | No test ran: unable to verify. |
| `held` | The test process never left: nothing stopped or released, evidence kept. |
| `refused` | A simulator UI order refused before anything started. |

`tools/export-worker-snapshots.sh` exports all five in both appearances.

The adapter's own recorded dialogues are test resources, not app fixtures:
`Resources/UnitExecutorFixtures/unit-executor-v3-{passed,failed,refused,denied,foreign,interrupted,remote}.jsonl`, copied
byte for byte from `claude-config`
`scripts/PreparedArtifacts/Tests/PreparedArtifactsTests/Fixtures/unit-executor-v3/` at
the pinned revision. `UnitExecutorChildTests` checks their digests, speaks each one
through the real conformer with `/bin/sh` in the adapter's place, and compares every line
the Worker wrote with the recorded owner's line where present. The interrupted
recording ends at the question. A stand-in copies the journal on receipt of the answer
before it exits. After a re-pin, copy them again and
update the digests in that test.
