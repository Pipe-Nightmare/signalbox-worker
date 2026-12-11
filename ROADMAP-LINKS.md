# Signalbox Worker — Roadmap links

Stable feature IDs map the entire planned construction set; `remaining` names construction no slice holds yet, and acceptance remains separate and pending.

```json
{
  "version": 1,
  "features": [
    {
      "id": "F-01",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "Native menu app and persistent per-user service",
      "slices": [
        "S-01",
        "S-02",
        "S-22"
      ],
      "remaining": [
        "Give the menu bar icon its ready, busy, paused and unavailable forms, and show owned storage and evidence locations in the Settings window once the service chooses them. S-22 built that window with pairing, service status, the battery preference and this Mac's facts; no slice holds the icon forms or the locations."
      ],
      "acceptance": {
        "state": "pending",
        "evidence": "Signed install on the MacBook; close/quit/reopen, duplicate UI, revoked permission and logout/restart behaviour observed; Greg approves native visual evidence."
      }
    },
    {
      "id": "F-02",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "Secure pairing and truthful readiness",
      "slices": [
        "S-03",
        "S-04",
        "S-14",
        "S-15"
      ],
      "remaining": [
        "Give the readiness check this Mac's enrolled identity so lease observation can be available; on a real Mac it is always unavailable today, and no documented step creates a Mac's enrolment"
      ],
      "acceptance": {
        "state": "pending",
        "evidence": "Real Studio/MacBook approval and pinned mutual TLS; revoked/unpaired peers refused; real capability, power, stale and unavailable transitions observed."
      }
    },
    {
      "id": "F-03",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "One globally admitted simulator",
      "slices": [
        "S-05"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Two competing real jobs plus local unmanaged simulator use never exceed one laptop simulator; waiting ticket and unavailable-state refusal observed."
      }
    },
    {
      "id": "F-04",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "Exact artifact and remote unit evidence",
      "slices": [
        "S-06",
        "S-07",
        "S-08"
      ],
      "remaining": [
        "Order a unit partition from the paired controller route: construct the executor and its pinned adapter child in the Worker service with this service's own process identity and chosen execution roots, and route an authenticated order to it. The seam is bound to the adapter as a pinned child process (D-05), so this needs a Core contract that delivers an order's trusted artifact declaration and run envelope, relocation evidence from the prepared-product producer (the adapter refuses a remote location without it), and, on each host, the pinned script active in the tooling checkout with its engine prepared.",
        "Bind the Worker's receipt transport seam to the paired controller connection. Needs a Core operation or stream that carries a receipt and its evidence, and a Control endpoint that takes it, validates the raw result and reports the gate's standing."
      ],
      "acceptance": {
        "state": "pending",
        "evidence": "Real Studio-built unit partition with matching manifest/environment and raw evidence; deliberate failure retained; complete local+remote gate has Studio-only proof."
      }
    },
    {
      "id": "F-05",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "Fenced recovery and safe pause/drain",
      "slices": [
        "S-09",
        "S-10"
      ],
      "remaining": [
        "Release a simulator reservation left held by an earlier run of the Worker service. Needs a lifecycle-reconciliation operation in claude-config's pinned lease backend, which today answers every request as blocked while such a reservation is on record, and a reviewed re-pin of that script here (D-04).",
        "Present the controller, renew an attempt and invalidate one from the paired controller route, and construct the supervisor with a chosen journal location in the service. Needs the same Core order contract as ordering a partition.",
        "Record the process the verifier's execution adapter started, so an attempt it leaves unconfirmed has something to stop. Needs the adapter to report its process group leader and start time through the owner seam.",
        "Construct the pause, drain and stop owner in the Worker service and reach it from the menu over the authenticated local connection, calling it after each collection and upload, and let installing or resuming clear a recorded stop. Needs the supervisor and executor constructed in the service with a chosen journal location, which waits on the same Core order contract as ordering a partition."
      ],
      "acceptance": {
        "state": "pending",
        "evidence": "Disconnect, sleep, restart, late/duplicate results and uncertain cleanup observed on real hosts; pause/drain/stop preserve claims and evidence correctly."
      }
    },
    {
      "id": "F-06",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "Simulator UI after real unit acceptance",
      "slices": [
        "S-11"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Accepted real remote unit and complete paired gate precede opt-in; declared real simulator UI partition respects Worker UI gate; physical and macOS pointer work stays local."
      }
    },
    {
      "id": "F-07",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "Reviewed native interface and real-host rollout",
      "slices": [
        "S-12",
        "S-13"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Native light/dark state captures inspected and explicitly accepted by Greg; signed two-host lifecycle, drain/disable and local-only fallback accepted separately."
      }
    },
    {
      "id": "F-08",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "The Studio app's palette in the Worker's menu",
      "slices": [
        "S-16",
        "S-17"
      ],
      "remaining": [],
      "acceptance": {
        "state": "accepted",
        "evidence": "2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-16 and S-17 landed and verified by unit tests and light/dark capture sets matching the Studio palette."
      }
    },
    {
      "id": "F-09",
      "milestone": "v1.0.0 — One trusted simulator worker",
      "title": "A menu that leads with what this Mac is doing",
      "slices": [
        "S-18",
        "S-19",
        "S-20",
        "S-21",
        "S-22",
        "S-23",
        "S-24"
      ],
      "remaining": [
        "Move the simulator place: fill it on acquire and drain it on release (Greg's brief of 2026-12-08, item 21, applied to the Worker). No slice holds it: a capture draws only the final frame, so it cannot be demonstrated headless, and only Greg's look can accept it."
      ],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg opens the real menu on a Mac in its setup, paired idle, busy and blocked states and says it leads with what the Mac is doing."
      }
    }
  ],
  "slice_only": {}
}
```
