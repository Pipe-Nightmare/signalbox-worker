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
| B-05 | P2 | Someone on the same network during the two minutes of pairing could make both Macs show the same code while sitting between them, and a person comparing the codes would then approve an impostor. Found by reading source on 2026-12-08, not by an attack: the code is the first four bytes (32 bits) of SHA-256 over the Worker's nonce, the controller's nonce and the controller's key fingerprint (`PairingStore.propose`, `ControllerConnection.begin`). The controller's side picks its nonce after it has seen the Worker's and nothing commits it beforehand, so an impostor that has opened its own request to the real Studio can search nonces until its code equals the Studio's, which takes about four billion hashes; the code also does not include the Worker's key. No listener exists yet, so nothing is exposed today, and a first link on a home network does not wait for this. Fix before the two-host acceptance in S-13 and `signalbox-control:S-18`: have each side commit to its nonce before either is revealed and put both public keys into the code, change the endpoint contract in `docs/INSTALLATION.md` and the Control listener together, and add a test that a controller choosing its nonce second cannot steer the code. |
| B-06 | P3 | The check the Worker applies to the Studio's certificate does not look at that certificate's own signature, although the code comment and docs/INSTALLATION.md say it does. Nothing is exposed by this: the TLS handshake proves the Studio holds the key and the Worker pins that key, so the certificate is only a container for it. Found 2026-12-08 while building S-14: `NativeTLSStream.validate` (`ControllerConnection.swift`) hands the leaf to the trust evaluation as its own anchor, and macOS does not verify the signature of an anchor, so a self-signed certificate with a corrupted or foreign signature passes. S-14's first scoped test run showed it, before `LinkCertificate.signed` was added to check this Mac's own certificate directly. Either verify the self-signature explicitly in `validate`, as `LinkCertificate.signed` does, with a test that a tampered certificate is refused, or correct the comment and the transport paragraph of docs/INSTALLATION.md to say that only validity and the key pin are checked. `signalbox-control` should be told if it repeats the claim. |
| B-07 | P3 | This Mac's readiness could stop updating until its background service is restarted, because the first of the three checks has no time limit. `NativeHostReadinessObserver.observe` (`ReadinessCollector.swift`) runs `/usr/bin/xcode-select -p` and waits for it with no deadline, while the other two child processes are killed after 25 s (`ReadOnlyProbe.run`). Since B-04 only one observation is out at a time, so one that never returns means no later one starts: the menu keeps the last report and ages it to stale, and a battery change or a controller's snapshot request never gets its answer. Pairing and the session reply are not affected. Read from the code while fixing B-04 on 2026-12-08; never seen to hang. Run that probe through `ReadOnlyProbe` with the same limit, and add a test that an observer whose probe never returns is given up on and the next observation starts. |
| B-08 | P2 | The full test gate (`./test/run.sh`) fails most runs on a test whose code has nothing wrong with it, so a correct change is turned away and whoever runs it has to work out why. It failed two of the three full runs made on 2026-12-08 once WKR-BIND's tests were in the tree (566c1ed): `RecoveryTests.aJournalThatCannotBeTrustedRefusesNewWorkAndSaysWhy` ends with `Caught error: .storage`, at a different point each time, and the other 166 tests pass. Cause, confirmed outside the app: `RecoveryJournal.init` takes the journal's lock with `flock` (a whole-file lock that lasts until every holder of the open file has let go) on a descriptor opened `O_CLOEXEC`. While another thread of the same process is starting a child, the half-made child briefly holds a copy of that descriptor, so closing the journal has not yet freed the lock, and opening the same directory again at once is refused as another lifetime still holding it. That test closes a journal and opens the same directory again several times. Before WKR-BIND few tests started a child beside it; `UnitExecutorChildTests` now starts dozens of `/bin/sh` stand-ins in parallel with it, which made a rare collision the usual one. A C probe doing the same open, lock, close, open, lock was refused 32 times in 6,607 with three threads starting `/usr/bin/true`, never in 2,666 with none, and never in 6,327 once the descriptor was also opened `O_CLOFORK` (never copied into a child). The Python probe beside it shows nothing either way: its threads did not overlap. The installed service opens its journal once per process, so this has been seen only in tests; a service restarted while the last one's child was still starting could meet it once. Next action: open the lock descriptor so a child never gets a copy (`O_CLOFORK`, after checking what macOS 14, the deployment target, does with that flag; or `FD_CLOFORK` set with `fcntl`), and add a test that closes and reopens one journal a few hundred times while another thread starts processes, which must fail before the change. Do not answer it by re-running the gate until it passes. Evidence: `~/.claude/runs/signalbox-worker/WKR-BIND/probe/` and `logs/gate-2.log`, `logs/gate-3.log` beside it. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
| H-01 | P3 | A test run can leave a few small folders behind in the temporary directory. `UnitExecutorChildTests`' `StandIn` removes its folder (`$TMPDIR/signalbox-unit-executor-<UUID>`) when it is released, but its `/bin/sh` child can still be writing its last marker file (`input-closed`) into that folder while it is being removed, and the folder is then left holding that one empty file. Eighteen were found and removed after three runs on 2026-12-08. Nothing reads them and the system clears that directory in time. Next action: remove until nothing is left; a patch that does it is at `~/.claude/runs/signalbox-worker/WKR-BIND/standin-cleanup.patch` (it applies to 566c1ed; no folder was left after either of the two full runs made with it, though three seen moments after the second were gone a minute later and so are taken to be another run's, still going). It did not land with WKR-BIND only because the two full runs made for it failed on B-08. |
