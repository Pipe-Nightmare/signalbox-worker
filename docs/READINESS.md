# Read-only readiness integration — S-04 remains open

The native candidate now reports actual observations through shared contracts, but default backend activation still prevents delivery from being complete.

S-04 is preserved on its owned branch, rebased onto the GitHub migration. It consumes Core exactly `456a8f3d6ce4b8642cd727480ecd449ce5ef2e1d` through `https://github.com/Pipe-Nightmare/signalbox-core.git`. The authoritative read-only producer source is claude-config `a323e52848aec3f4508a153e53b627b710742e53`; activation of that source in the existing private tooling checkout belongs to the parent and still needs its separate preservation-plan approval. S-04 stays unstruck and F-02 stays 1/2 until the actual default backend demonstration and remaining delivery check are complete. The old preserved candidate receipt is historical evidence, not the new source gate.

## Actual observation and provenance

`NativeHostReadinessObserver` reads selected Xcode and SDK metadata, verifier content hash, OS/architecture, storage, native power, memory pressure and console-user identity. A fixed bounded `/usr/bin/xcrun simctl list runtimes --json` query supplies available runtime identifiers, exact builds and supported model identifiers, including modern cryptex runtimes. It does not boot or prepare a simulator. Malformed/missing runtime data stays incomplete; a successful empty inventory is distinct from failed discovery. Injected filesystem roots remain permanent immutable test seams.

`AuthoritativeLeaseObserver` calls only the versioned `verification-fleet.py --mode worker` producer and verifies the mature backend source digest before invoking it. It validates schema 1, kind `worker_resource_observation`, API 1, producer digest and caller-owned sequence. Source statuses map conservatively to Core source status and canonical lease/blocker values. The mature producer owns occupancy interpretation, including unmanaged/transitional simulators; Swift neither parses lease-state files nor substitutes policy. Even observed availability grants no admission. A failed read retains the original last-good source timestamp and occupied lower bound while withdrawing availability. Local XPC/export records retain source statuses and blockers separately from canonical network values.

The default root is the active private `~/.claude` checkout. No private script is copied into this public repository. The observer accepts genuinely supplied machine/session provenance through its injected initializer; the current production composition has no approved Worker enrollment provenance, so it supplies none and explicitly blocks readiness. It never promotes a locally generated source ID, a live process or a successful connection into enrollment. Actual target-MacBook enrollment and host acceptance remain pending.

## Shared context, publication and recovery

The collector assesses Core `ReadinessRequirements` supplied by the authenticated controller: complete architecture, SDK, Xcode version/build, verifier/protocol, runtime identifier/build/model, work kind and explicit storage requirement. There is no production default disk threshold. Unknown or cleared context blocks. The synthetic fixture values are visibly labelled and never installed as production requirements.

The existing pinned outbound controller transport explicitly encodes protocol 1.1 `readinessSnapshot` frames, containing the canonical Core report and ordered full work/resource event. Authenticated `readinessContext` messages must name this exact source. Snapshot requests must also match; the Worker collects a new full event and replies with the request UUID in `inReplyTo`, without sending a duplicate unsolicited event at the same sequence. The permanent authenticated controller fixture exercises these actual encode/decode/handler/write paths and the Core receiver, including replay rejection and receipt-clock age. A separate bulk stream cannot block the control frame. Admission, execution, pause/drain and cancellation remain outside this slice and rejected by the pairing vocabulary.

The helper owns the publisher and increments its sequence for ten-second heartbeats and significant native changes. Restart changes generation. Report and work are one canonical snapshot. Native receipt wrappers delegate acceptance/recovery to Core; partial, unreadable, reordered and restarted data retain known work and original age. Local polling never refreshes an unchanged sequence. Controller contact is measured independently from authenticated receipts, not the native observation clock. Lost/revoked controller context is cleared; a persistence failure during revocation cannot retain the trusted requirement context. Battery preference is explicit and retained; unknown power never becomes consent.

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

The continuation receipt records the new actual gate, app-only coverage and inspected native evidence. Default backend activation and its fresh actual native export remain required before landing/striking this slice. Keep the candidate and existing evidence intact. Real-unit/whole-gate/lifecycle/simulator-UI/visual first-look/target-host acceptance remain separately pending in their owning slices. S-05 still requires the mature owning admission/write contract; observed free capacity is never that contract.
