# Signalbox Worker — Issues

Bugs and housekeeping for this repo. See `REPO-01` in
[`app-standards/standards/repo.md`](https://gitlab.com/tools5921030/app-standards).

- **Portfolio standard violations** go in `FIX-BACKLOG.md`, keyed to an `APP-*` /
  `WEB-*` / `REPO-*` rule and closed with `/fix-standard`.
- **Planned product work** goes in `ROADMAP.md`.
- **Everything else** — defects, chores, cleanups, decisions owed — goes here.

IDs are local to this repo and permanent: `B-NN` for defects, `H-NN` for housekeeping.
Never reuse a number, so commit messages and branch names stay readable.

Severity matches the standards: **P1** = blocks release or loses data · **P2** =
correctness or reproducibility · **P3** = hygiene.

This file contains open work only. Remove an item when it is done; git history is the
record.

## Promotion

If an item here also exists in another repo, it stops being a local issue and becomes a
candidate rule in `app-standards/standards/`. **Move it there, don't copy it here.**
These repos are seeded from each other, so a bug seen twice will be present five times,
and no per-repo list can notice that.

## Bugs

| ID | Sev | Evidence and next action |
|---|---|---|
| B-01 | P3 | The readiness export names the missing-identity blocker twice. The lease producer already reports "machine/session identity unavailable" and `AuthoritativeLeaseObserver.map` appends its own copy, so `leaseObservation.blockers` in the 2026-12-08 default export lists it twice; the menu is unaffected. Append the Worker's copy only when the producer's list lacks it, with a test for the unsupplied-identity case. |
| B-04 | P2 | The Worker's background service can stop answering the menu app while it checks whether this Mac is ready, because the check runs on the thread its replies need. `ReadinessService.sample` (`HeartbeatPublisher.swift`) calls `ReadinessCollector.collect` synchronously on the main actor once a second, and the default collector runs three child processes (`xcode-select`, `simctl list runtimes`, the lease producer). That same observation took 0.8 to 2.4 s in 30 of 32 app-hosted runs on 2026-12-08 and 6.5 s and 20.3 s in the other two (`~/.claude/runs/signalbox-worker/S-06/b02-runs`, `B-02/b02-runs`), while `ServiceSupervisor.pairing` and `.readiness` reply only after a main-actor hop and the client gives up after 5 s. Read from the code while fixing B-03; not yet seen on a real host, because none has been observed. Collect off the main actor (the B-03 test does this for the export path through `WorkerOptions.localContact`), keep one sample in flight at a time, and add a test that a reply arrives while a probe is blocked. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
