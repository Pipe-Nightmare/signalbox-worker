# Worker receipts and evidence

After an attempt finishes, the Worker gathers what the attempt left behind into a receipt
the Studio can check for itself, and sends the receipt and its evidence to the Studio.

Construction only. No receipt has been sent to a real Studio: Core has no operation that
carries one, Control's receipt endpoint is not built, and nothing in the service
constructs a collector or an uploader. Every check here ran against recorded invocations
and a stand-in for the Studio. See [acceptance](ACCEPTANCE.md) for what is still owed.

## What a receipt is

A receipt is this Worker's observation of one partition. It is never a gate, a landing
or an acceptance, and it says so (`fullGateProof` is always false). Only the Studio
validates the raw results, checks that the attempt is still the current one, aggregates
the gate and writes any proof.

It carries, word for word:

- the attempt: the controller with its epoch, the run, the partition and the generation;
- the admitted work: candidate, plan, configuration, manifest hash, provenance hash and
  environment;
- what was expected to run: the admitted bundles and the declared selection. The landed
  adapter runs the whole residual unit selection, which names no tests, so the exact
  expected test set is the Studio's to resolve;
- what the adapter says ran: its own Core `ResultReceipt` (owner, parse state, bundles,
  every test with its outcome), with the failed and the skipped tests listed again;
- the exit code, this Worker's reading (tests passed, tests failed or unable to verify)
  and every check that reading did not meet;
- every piece of evidence, by its path inside the attempt's own directory, with its size
  and SHA-256.

No path on this Mac is in a receipt. The same evidence always gives the same bytes, so a
receipt is known by the hash of its own bytes (its reference).

## Pieces

| File | Role |
|---|---|
| `Services/WorkerService/ResultCollector.swift` | Reads one attempt's directory beneath the evidence root and builds the receipt. |
| `Services/WorkerService/ReceiptUploader.swift` | Sends a receipt and its evidence through the transport seam and keeps what became of each. |
| `Services/WorkerService/ExecutionFixture.swift` | App-only: the stand-in Studio and the replays. Not compiled into the helper. |
| `Apps/Worker/AttemptDetailView.swift` | The attempt's native detail, now with its receipt. |

## What is collected

From `<evidence root>/<reservation identity>`, and nowhere else:

| Kind | What | Bound |
|---|---|---|
| Raw result | Every regular file in `test.xcresult`, each hashed where it lies. | 20,000 files, 4 GiB. |
| Log | Every `*.log` beside it (`test.log`, `simulator-shutdown.log`). | 256 KiB of each is sent. |
| Record | Every other regular file (`selection.json`, `invocation.json` and whatever else the adapter leaves). | 32 MiB each. |

A log longer than 256 KiB is sent as its first 64 KiB and its end around one marker line
that says how many bytes were left out. The receipt says the log was cut and gives the
whole log's size and hash; the whole log stays on the Worker. A log longer than the
adapter's own 16 MiB bound is not its log and is a gap.

Nothing is parsed again here. Result extraction belongs to the verifier's adapter; the
receipt repeats its parse state and its tests.

## Complete, or exactly why not

Collection is complete only when there is no gap. Each gap is a fact about the evidence:

| Gap | Meaning |
|---|---|
| `location` | The result is not in this attempt's own directory beneath the evidence root. Nothing was read. |
| `rawResultMissing`, `rawResultEmpty`, `rawResultTooLarge` | No raw result bundle, no file in it, or more than its bounds. |
| `logMissing`, `logOverBound` | No `test.log`, or a log longer than the adapter keeps. |
| `recordMissing`, `recordTooLarge` | `selection.json` or `invocation.json` is absent, or a record is over its bound. |
| `unsafeEntry` | A link, a special file, a file with a second name, an unknown directory, or a file that could not be read whole. It was not followed and is not listed. |
| `extractionMissing`, `extractionUnparseable` | The adapter found no result, or could not read it. |

A gap never leaves "tests passed" standing: the receipt then says "unable to verify". A
failure stays a failure beside a gap, and a run in which no test ran is never a pass.

## Where evidence is read from

Only the attempt's own directory: the evidence root must be canonical, the directory's
name must be the reservation's lower-case identifier, and the directory must be a real
private directory of this user with no link on the way. A result that lies anywhere else
gets the `location` gap. Items are read by relative path; `..`, an absolute path, an
empty part, or a link put there after collection is refused.

Collecting and sending use file calls only. Neither file starts a process, and a file
name is only ever a name: it is listed and sent as it is.

## Sending

`ReceiptTransport` is this product's own seam, three calls: offer a receipt and learn
what the Studio already holds, send one bounded piece of one item, and ask the Studio to
check and keep the receipt. It will be replaced by Core's contract when there is one.

- **Again changes nothing.** The Studio is asked what it holds and only the rest is sent.
  A receipt it already keeps is not sent again.
- **One receipt per attempt.** A second, different receipt for an attempt already
  reported is refused and the first is kept, so a failure is never replaced.
- **Interrupted is not lost.** If the transport fails, the upload is "interrupted", the
  evidence is where it was, and the next try carries on with what is missing. Once the
  Studio has said it holds a receipt, a later failure to reach it does not unsay that.
- **Changed evidence is not sent as that receipt.** Every item is read again and hashed
  on its way out; a file that no longer matches stops the upload before its last piece.
- Nothing here removes, moves or rewrites evidence.

## What the Studio says

Gate, landing and acceptance are each the Studio's own word, repeated and never worked
out from the tests. Until the Studio gives one each is unknown, and a status this Worker
does not recognise also reads as unknown. "Tests passed" never becomes "Gate passed".

| Shown | When |
|---|---|
| Gate status unknown, Landing status unknown, Acceptance status unknown | Nothing heard. |
| Gate pending, Landing pending, Acceptance pending | The Studio said so. |
| Gate passed, Landed, Accepted | The Studio said so. |
| Gate not passed, Not landed, Not accepted | The Studio said so. |

## Limits

- The transport seam is provisional and nothing binds it to a controller connection.
- Given the owner of attempt authority, the uploader keeps its outbox in the recovery
  journal and withholds the receipt of an attempt that lost its authority; without one
  the outbox is in memory only. See [recovery](RECOVERY.md).
- The whole raw result is sent, file by file; nothing is compressed or deduplicated
  beyond files with the same bytes.
- Logs can name paths on this Mac. They go only to the paired Studio.
- No evidence is ever cleaned up here.

## Fixtures

`tools/run-worker.sh --built --receipt-fixture <name> --receipt-scratch <existing owned
directory> --capture <new png> --state <new json>` replays one order through the real
executor, collector and uploader, with the recorded runner in the adapter's place and a
stand-in in the Studio's. It starts no process, runs no test and contacts no Studio, and
says so in what it exports (`xcodeInvoked: false`, `studioContacted: false`).

| Name | Shows |
|---|---|
| `delivered` | A passing attempt's receipt, held by the stand-in, with gate, landing and acceptance pending. |
| `failed` | A failing attempt's receipt with the failed test named, held. |
| `zero-tests` | An attempt in which no test ran: unable to verify, held as that. |
| `interrupted` | The connection drops after two pieces: nothing kept by the stand-in, all evidence still on the Worker. |
| `repeated` | The same receipt sent twice: the second try sends nothing and one receipt is kept. |

`tools/export-worker-snapshots.sh` exports all five in both appearances.
