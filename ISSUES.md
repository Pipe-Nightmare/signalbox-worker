# Signalbox Worker — Issues

Bugs and housekeeping for this repo. See `REPO-01` in
[`app-standards/standards/repo.md`](https://gitlab.com/tools5921030/app-standards).

- **Portfolio standard violations** go in `FIX-BACKLOG.md`, keyed to an `APP-*` /
  `WEB-*` / `REPO-*` rule and closed with `/fix-standard`.
- **Planned product work** goes in `ROADMAP.md`.
- **Everything else** — defects, chores, cleanups, decisions owed — goes here.

IDs are local to this repo and permanent: `B-NN` for defects, `H-NN` for housekeeping.
Never reuse a number, so commit messages and branch names stay readable.

Each open row's evidence cell starts with its lane, as [LANES.md](LANES.md#issues) assigns it.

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
| B-05 | P2 | Lane W1. Someone on the same network during the two minutes of pairing could make both Macs show the same code while sitting between them, and a person comparing the codes would then approve an impostor. Found by reading source on 2026-12-08, not by an attack: the code is the first four bytes (32 bits) of SHA-256 over the Worker's nonce, the controller's nonce and the controller's key fingerprint (`PairingStore.propose`, `ControllerConnection.begin`). The controller's side picks its nonce after it has seen the Worker's and nothing commits it beforehand, so an impostor that has opened its own request to the real Studio can search nonces until its code equals the Studio's, which takes about four billion hashes; the code also does not include the Worker's key. No listener exists yet, so nothing is exposed today, and a first link on a home network does not wait for this. Fix before the two-host acceptance in S-13 and `signalbox-control:S-18`: have each side commit to its nonce before either is revealed and put both public keys into the code, change the endpoint contract in `docs/INSTALLATION.md` and the Control listener together, and add a test that a controller choosing its nonce second cannot steer the code. Blocked by (2026-12-09, not resolved): the Control half. `signalbox-control` already listens and derives the same code from the same three inputs (`LinkCode.derive` and the `ControllerHello` reply in `Services/ControlService/LinkListener.swift`, on its `origin/master` at `e146220`), so changing the Worker's derivation or exchange alone would make every pairing with the Studio show two different codes. No `signalbox-control` item records the change, and the unattended run that found this may edit only this repository and lands nothing. Greg must file the Control half (commit before reveal and both public keys in the code, against the same contract change in `docs/INSTALLATION.md`) and schedule both repositories' changes to land together; this row is runnable once that item exists. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
