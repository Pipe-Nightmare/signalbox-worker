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
| B-05 | P2 | Someone on the same network during the two minutes of pairing could make both Macs show the same code while sitting between them, and a person comparing the codes would then approve an impostor. Found by reading source on 2026-12-08, not by an attack: the code is the first four bytes (32 bits) of SHA-256 over the Worker's nonce, the controller's nonce and the controller's key fingerprint (`PairingStore.propose`, `ControllerConnection.begin`). The controller's side picks its nonce after it has seen the Worker's and nothing commits it beforehand, so an impostor that has opened its own request to the real Studio can search nonces until its code equals the Studio's, which takes about four billion hashes; the code also does not include the Worker's key. No listener exists yet, so nothing is exposed today, and a first link on a home network does not wait for this. Fix before the two-host acceptance in S-13 and `signalbox-control:S-18`: have each side commit to its nonce before either is revealed and put both public keys into the code, change the endpoint contract in `docs/INSTALLATION.md` and the Control listener together, and add a test that a controller choosing its nonce second cannot steer the code. |
| B-06 | P3 | The check the Worker applies to the Studio's certificate does not look at that certificate's own signature, although the code comment and docs/INSTALLATION.md say it does. Nothing is exposed by this: the TLS handshake proves the Studio holds the key and the Worker pins that key, so the certificate is only a container for it. Found 2026-12-08 while building S-14: `NativeTLSStream.validate` (`ControllerConnection.swift`) hands the leaf to the trust evaluation as its own anchor, and macOS does not verify the signature of an anchor, so a self-signed certificate with a corrupted or foreign signature passes. S-14's first scoped test run showed it, before `LinkCertificate.signed` was added to check this Mac's own certificate directly. Either verify the self-signature explicitly in `validate`, as `LinkCertificate.signed` does, with a test that a tampered certificate is refused, or correct the comment and the transport paragraph of docs/INSTALLATION.md to say that only validity and the key pin are checked. `signalbox-control` should be told if it repeats the claim. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
