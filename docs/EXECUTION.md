# Worker unit execution

The Worker decides whether one ordered unit partition may run, hands it to the verifier's
execution adapter once, and reports the tests that ran and where the raw result lies.

Construction only. No Xcode test has been started by this product, the adapter is not
linked into it, and no controller can order a partition yet. See
[acceptance](ACCEPTANCE.md) for what is still owed.

## What decides

The test run itself belongs to the verifier's execution adapter in `claude-config`
(`scripts/PreparedArtifacts`, `UnitExecutor`, contract `UNIT-EXECUTION.md`, commit
`139fd6bc45b5f636f18ee4742d6ce024a5e32b89`). It owns the fixed `xcodebuild …
test-without-building` invocation, the test process group and the result extraction.
The Worker holds no command, argument list, test filter or build step, and nothing in it
can make one.

Attempt identity and currency belong to Core's attempt authority, pinned at Core
`d56f1ca8e8930656581c3bac222c9e1b3608d4fd`. Eligibility at the remote location belongs to
Core's artifact policy. The simulator place belongs to the pinned lease backend
([admission](ADMISSION.md)).

What the Worker adds is the native owner around those three: the checks before a run, the
answers to the adapter's three owner questions, and a second reading of what comes back.

## Pieces

| File | Role |
|---|---|
| `Services/WorkerService/PartitionExecutor.swift` | The owner: order checks, Core authority, the adapter seam, the reading of a result and the report the menu shows. |
| `Services/WorkerService/OwnedProcessRunner.swift` | Runs one fixed command in its own process group with a bounded, kept log. Its only production command stops the one reserved simulator. |
| `Services/WorkerService/AdmissionCoordinator.swift` | `claim` and `finish`: the backend's current reply for a reservation, and giving it back after a run. |
| `Services/WorkerService/ExecutionFixture.swift` | App-only recorded stand-ins and replays through the real executor. Not compiled into the helper. |
| `Apps/Worker/AttemptDetailView.swift` | Native view and headless capture of one attempt. |

## The seam

`UnitRunning`, `UnitRunOwner`, `UnitRunAuthorization` and `UnitRunRecord` mirror the
adapter's public API one for one (`UnitExecutor.execute`, `UnitExecutionOwner`,
`UnitExecutionAuthorization`, `UnitExecutionResult`). A binding to the real adapter is a
thin conformance and nothing more.

That binding does not exist. The adapter is a private Swift library that finds its
scripts from its own source location, so this public project cannot depend on it without
a ruling on how ([DECISIONS.md](../DECISIONS.md) D-05). Three further things are missing
before a real partition can run, none of them in this repository:

- Core has no control operation that delivers an order's trusted parts (the artifact
  declaration and the run envelope), so the paired route still refuses
  `executePartition`.
- The adapter refuses a remote location, because the prepared-product producer does not
  yet prove relocation.
- The adapter needs its own private descriptors and a real one-simulator enrolment on the
  host.

Until then nothing in the service constructs a `PartitionExecutor`, and the menu keeps
saying "Execution disabled".

## Before a run

`execute` refuses, in this order, and starts nothing when it does:

1. The command's artifact is not the declared one, or is not in the cache.
2. The cached manifest no longer hashes to what was admitted.
3. The work is simulator UI, pointer UI or physical-device work. Unit only.
4. The selection is anything but the whole residual unit partition. The landed adapter
   carves nothing.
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
process as its owner, and the adapter is called once. It asks three things:

- **Is this still current?** Core's authority is advanced to now first. An attempt that
  was not renewed inside the authorization window (90 seconds) has expired and is never
  current again. The answer carries the admitted manifest, both digests and the cached
  package untouched.
- **Is the simulator still reserved?** The lease backend is asked again and its own reply
  line is passed on, original token included. A reply that is no longer this reservation
  is no answer.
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
anything other than its five fixed fields naming this attempt's own package, simulator,
arena and result.

A claimed pass also fails to stand when no test ran, when every test in an expected
bundle was skipped, when an expected bundle is missing or an unexpected one appears, when
collection was incomplete or named a test twice, when a failed test sits beside exit 0,
when the raw result bundle or the log is missing, when cleanup is unconfirmed, or when
Core no longer held the attempt as current at the end.

Core hears the same outcome. Cleanup is recorded as confirmed only when both the adapter
and this owner's own release say so; otherwise Core quarantines this Worker and refuses
its next order.

## What is kept

Each attempt's records live in `<evidence root>/<reservation identity>`: the adapter's
`selection.json`, `invocation.json`, `test.log`, `test.xcresult` and `execution.json`,
plus this owner's `simulator-shutdown.log`. Nothing here deletes them. The report shows
the raw result and log relative to the evidence root; no absolute path leaves the
service.

When cleanup is unconfirmed the reservation stays held, the cached object stays
referenced and the evidence stays where it is. Nothing is assumed free.

## Limits

- Nothing renews an attempt during a run except a caller of `renew`; routine renewal
  belongs to the controller route, which is not built. What happens when an attempt
  loses its authority, and how an unconfirmed cleanup is settled, are in
  [recovery](RECOVERY.md).
- Attempt authority is kept in the recovery journal when the owner is given one. Cache
  references are in memory only; reconciling references an unconfirmed attempt's
  package again.
- The production execution roots beneath configured BuildDrive storage are not chosen.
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
