---
roadmap:
  updated: 2026-12-08
  milestone: "v1.0.0 — One trusted simulator worker"
  state: in-progress
  target: null
  blocked_by: []
---

# Signalbox Worker — Roadmap

The native fixture menu and signed per-user service are constructed and tested; local client reconnect and idle stop are demonstrated. The native pairing boundary is constructed with fixture, loopback mutual TLS and signed local XPC checks, and its pairing request names this Mac with the machine its readiness reports carry. A menu action makes this Mac's own link identity, a key and self-signed certificate in its login Keychain; no real Mac has made one yet. Read-only readiness is constructed and reads the default lease producer. One-simulator admission is constructed over the pinned lease backend and stays unavailable until the host is enrolled. Exact artifact admission is constructed against synthetic local packages and is not yet wired to a controller. Unit partition execution is constructed as the native owner around the verifier's execution adapter and tested with recorded invocations; the adapter is not linked and no Xcode test has been run by the Worker. A finished attempt's evidence is collected into a receipt and sent through the Worker's own transport seam, tested against a stand-in for the Studio; no receipt has reached a real Studio. Real paired-host acceptance, real execution and broader host/visual acceptance remain pending. The [specification](SPEC.md) wins where this file differs. The first slice becomes eligible when signalbox-core’s S-01 fixture/contract foundation lands; it can run against a fake controller. Later paired acceptance never blocks that foundation.

## v1.0.0 — One trusted simulator worker

| Feature | Notes | Progress |
|---|---|---|
| Native menu app and persistent per-user service | F-01; fixture menu and signed per-user lifecycle constructed; local reconnect/idle stop demonstrated; separate host/visual acceptance remains pending. | F-01: 2/2 slices; acceptance: pending; Signed install on the MacBook; close/quit/reopen, duplicate UI, revoked permission and logout/restart behaviour observed; Greg approves native visual evidence. |
| Secure pairing and truthful readiness | F-02; native pairing and read-only readiness constructed and tested; the pairing request names this Mac and the menu shows the same eight characters the Studio will; the default lease producer is read under the D-04 pin; a menu action makes this Mac's own link identity and the menu then shows its key's fingerprint, tested with an in-memory keychain and a throwaway keychain file and never on a real Mac; real paired-host acceptance remains pending. | F-02: 4/4 slices; remaining: Give the readiness check this Mac's enrolled identity so lease observation can be available; on a real Mac it is always unavailable today, and no documented step creates a Mac's enrolment; acceptance: pending; Real Studio/MacBook approval and pinned mutual TLS; revoked/unpaired peers refused; real capability, power, stale and unavailable transitions observed. |
| One globally admitted simulator | F-03; one-simulator admission constructed and tested against recorded replays of the pinned lease backend; host enrolment and real-host acceptance remain pending. | F-03: 1/1 slices; acceptance: pending; Two competing real jobs plus local unmanaged simulator use never exceed one laptop simulator; waiting ticket and unavailable-state refusal observed. |
| Exact artifact and remote unit evidence | F-04; artifact admission into an owned content-addressed cache constructed and tested with synthetic local packages; unit partition execution constructed around the verifier's execution adapter seam and tested with recorded invocations; receipts with raw results, identities and bounded logs constructed behind the Worker's own transport seam and tested against a stand-in Studio; binding the execution seam to the adapter (D-05), binding the receipt seam to a Core contract and Control's endpoint, the controller transfer and order routes and separate acceptance remain pending. | F-04: 3/3 slices; remaining: Bind the Worker's unit execution seam to the verifier's execution adapter and order it from the paired controller route. Needs the D-05 ruling, a Core contract that delivers an order's trusted artifact declaration and run envelope, and relocation evidence from the prepared-product producer.; Bind the Worker's receipt transport seam to the paired controller connection. Needs a Core operation or stream that carries a receipt and its evidence, and a Control endpoint that takes it, validates the raw result and reports the gate's standing.; acceptance: pending; Real Studio-built unit partition with matching manifest/environment and raw evidence; deliberate failure retained; complete local+remote gate has Studio-only proof. |
| Fenced recovery and safe pause/drain | F-05; construction and separate acceptance remain pending. | F-05: 0/2 slices; open: S-09, S-10; acceptance: pending; Disconnect, sleep, restart, late/duplicate results and uncertain cleanup observed on real hosts; pause/drain/stop preserve claims and evidence correctly. |
| Simulator UI after real unit acceptance | F-06; construction and separate acceptance remain pending. | F-06: 0/1 slices; open: S-11; acceptance: pending; Accepted real remote unit and complete paired gate precede opt-in; declared real simulator UI partition respects Worker UI gate; physical and macOS pointer work stays local. |
| Reviewed native interface and real-host rollout | F-07; construction and separate acceptance remain pending. | F-07: 0/2 slices; open: S-12, S-13; acceptance: pending; Native light/dark state captures inspected and explicitly accepted by Greg; signed two-host lifecycle, drain/disable and local-only fallback accepted separately. |

The first phase proves remote unit execution without compiling on the Worker. Simulator UI is a second phase of this milestone, disabled until the real remote unit and paired whole-gate evidence are accepted. Finishing construction does not mark the milestone shipped. No date is committed.

## Deliberately not doing

Remote compilation/package resolution, signing services, Git credentials, pushes, queue/runner duplication, physical-device dispatch, macOS pointer-driving UI, cloud scheduling, public store/marketing enrollment and release/upload actions are outside this milestone. The Studio’s iPad stays separate device evidence.

## Parking lot

Additional workers, broader Xcode compatibility and measured laptop feasibility beyond the initial one-simulator policy require later evidence and scope. No scheduled benchmark is planned.
