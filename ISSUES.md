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
| B-05 | P2 | Someone on the same network during the two minutes of pairing could make both Macs show the same code while sitting between them, and a person comparing the codes would then approve an impostor. Found by reading source on 2026-12-08, not by an attack: the code is the first four bytes (32 bits) of SHA-256 over the Worker's nonce, the controller's nonce and the controller's key fingerprint (`PairingStore.propose`, `ControllerConnection.begin`). The controller's side picks its nonce after it has seen the Worker's and nothing commits it beforehand, so an impostor that has opened its own request to the real Studio can search nonces until its code equals the Studio's, which takes about four billion hashes; the code also does not include the Worker's key. No listener exists yet, so nothing is exposed today, and a first link on a home network does not wait for this. Fix before the two-host acceptance in S-13 and `signalbox-control:S-18`: have each side commit to its nonce before either is revealed and put both public keys into the code, change the endpoint contract in `docs/INSTALLATION.md` and the Control listener together, and add a test that a controller choosing its nonce second cannot steer the code. |
| B-07 | P3 | This Mac's readiness could stop updating until its background service is restarted, because the first of the three checks has no time limit. `NativeHostReadinessObserver.observe` (`ReadinessCollector.swift`) runs `/usr/bin/xcode-select -p` and waits for it with no deadline, while the other two child processes are killed after 25 s (`ReadOnlyProbe.run`). Since B-04 only one observation is out at a time, so one that never returns means no later one starts: the menu keeps the last report and ages it to stale, and a battery change or a controller's snapshot request never gets its answer. Pairing and the session reply are not affected. Read from the code while fixing B-04 on 2026-12-08; never seen to hang. Run that probe through `ReadOnlyProbe` with the same limit, and add a test that an observer whose probe never returns is given up on and the next observation starts. |
| B-11 | P2 | On a heavily loaded Mac the full gate fails in the suites that start child processes, on unchanged `master`. Seen 2026-12-10 by the unattended run that fixed B-10, with load averages of 16 to 31 on this 10-core Mac from other sessions: `./test/run.sh` at `4498536`, with no change, failed 8 tests (`master-4498536-gate.log` in that run's BuildDrive folder), among them `AdmissionTests.productionLaunchIsFixedPinnedAndCarriesNoBorrowedEntitlement`, `ownedChildExchangesOneBoundedLineAndIsNeverReusedAfterAFailure` and `aLineTheChildWritesLateIsRefusedBeforeTheNextRequest` (each `.timeout` after about 5 s), `UnitExecutorChildTests.aRecordedRefusalLeavesTheDialogueIntactForTheNextRun`, `anAnswerThatCannotBeCarriedIsARefusalAndEveryQuestionReachesItsOwnMethod` and `theAdaptersRecordedRunsAreSpokenLineForLineByOneChild` (about 10 s), `RecoveryTests.anExpiredAttemptStopsOnlyItsOwnProcessGroupAndLeavesItsEvidenceAsItWas` and `UnitExecutionTests.theProcessRunnerStopsItsOwnGroupAndKeepsTheLog`; two full runs of the B-10 tree failed the same kind of test the same way. The same five suites passed alone on the B-10 tree (59 tests), and full runs of the B-06 and B-07 trees passed the same morning. Nothing points at product code: each failure is a fixed test deadline running out. Next action: decide whether those deadlines should allow for a loaded host or the gate must run only on a quiet one, and whether `heavy` should count load from processes outside its leases. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
| H-01 | P3 | A test run can leave a few small folders behind in the temporary directory. `UnitExecutorChildTests`' `StandIn` removes its folder (`$TMPDIR/signalbox-unit-executor-<UUID>`) when it is released, but its `/bin/sh` child can still be writing its last marker file (`input-closed`) into that folder while it is being removed, and the folder is then left holding that one empty file. Eighteen were found and removed after three runs on 2026-12-08. Nothing reads them and the system clears that directory in time. Next action: remove until nothing is left; a patch that does it is at `~/.claude/runs/signalbox-worker/WKR-BIND/standin-cleanup.patch` (it applies to 566c1ed; no folder was left after either of the two full runs made with it, though three seen moments after the second were gone a minute later and so are taken to be another run's, still going). It did not land with WKR-BIND only because the two full runs made for it failed on B-08. |
