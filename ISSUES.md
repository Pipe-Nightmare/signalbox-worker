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
| B-03 | P2 | The app-hosted suite fails on a busy host because a timed check shares the main thread with slow ones. `PairingTests.actualAuthenticatedXPCForwardsFixturePairingAndExplicitApproval` allows 2 seconds for a reply whose service hop needs the main actor, while `ReadinessTests.actualLocalReadOnlyObservationExportsExplicitUnknownLeaseAndContact` runs the real lease producer synchronously on it (1.1 s on a quiet host, 4.4 s on 2026-12-08 with every build slot held), so the reply timed out as `.unavailable` in one S-06 gate and in 1 of 8 runs of all 80 tests (same log). The artifact suite renders one fixture at a time and yields for this reason. Run the observation off the main actor or serialise the timed check; do not just raise the timeout. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
