# Developing Signalbox Worker

## Working with this checkout

The supported baseline is macOS 14 or later. Core uses the Swift 6.0 package toolchain;
the native apps require Xcode and their configured signing environment.
The current launchers also depend on the maintainer’s private `~/.claude/scripts` build
and verification tools. Those tools are not bundled here, so a fresh public clone does
not yet provide a standalone build-and-test setup. Read the linked component guide
before running a command; fixture previews do not establish real-host acceptance.

[Documentation index](README.md) · [Contributing](CONTRIBUTING.md)

## Component guide

Signalbox Worker lets another Mac execute the Studio’s already-built simulator tests while the Studio keeps control of the gate and landing.

This is an internal native macOS menu bar app and per-user background service, planned for Greg’s 16 GB MacBook Pro first. The native fixture menu and signed per-user helper are implemented and tested. Local client reconnect and idle-stop behaviour are demonstrated. The pairing boundary is implemented with fixture approval, actual loopback mutual TLS, per-user secure pin storage and authenticated local XPC checks; each pairing request names this Mac with the machine its readiness reports carry, and the menu shows that machine's first eight characters; a menu action makes each Mac's own link identity in its login Keychain and shows its key's fingerprint, which no real Mac has done yet; real two-host pairing remains pending. Read-only readiness and one-simulator admission are implemented and tested against the pinned lease script and recorded replays of it; admission stays unavailable until the host is enrolled. Artifact admission into an owned content-addressed cache is implemented and tested with synthetic local packages; no controller route feeds it yet. Unit partition execution is implemented as the native owner around the verifier’s execution adapter and tested with recorded invocations; the adapter is not linked but bound as a child process pinned by exact digest (D-05), exercised with its own recorded dialogues and a stand-in child; nothing can order a partition and no Xcode test has been run by the Worker. Collecting a finished attempt's evidence into a receipt and sending it are implemented behind the Worker's own transport seam and tested against a stand-in for the Studio; no receipt has been sent to a real Studio. Fencing an attempt that lost its authority, a recovery journal that outlives the service and reconciliation before new work are implemented and tested with recorded invocations, stand-in service lifetimes and harmless local processes; nothing in the service constructs them and no real attempt has been fenced. Pausing new work, stopping the service after its current work and stopping current work are implemented as three separate controls over the same authority and journal, and tested with stand-in service lifetimes; nothing in the service constructs their owner, the installed menu does not offer them and no real service has been paused or stopped this way. Real remote execution, MacBook/two-host rollout, broader lifecycle acceptance and Greg’s visual approval remain pending.

- [Specification](../SPEC.md) defines the Worker’s boundaries.
- [Roadmap](../ROADMAP.md) and [slices](../SLICES.md) plan v1.0.0; [feature links](../ROADMAP-LINKS.md) retain pending acceptance.
- [Integration ownership](INTEGRATION.md) maps the original fleet plan and cross-repository prerequisites.
- [Agent guidance](../CLAUDE.md), [issues](../ISSUES.md), [standards backlog](../FIX-BACKLOG.md) and [decisions](../DECISIONS.md) keep construction separate from approval.

Shared contracts and the canonical three-repository architecture live in [signalbox-core](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md). [signalbox-control](https://github.com/Pipe-Nightmare/signalbox-control) owns the Studio service and native dashboard. The mature Python/shell lease and verifier adapters stay in `claude-config`.

Run `./test/run.sh` for the native app gate and `./tools/run-worker.sh --fixture active` for the native fixture menu. [Native foundation](NATIVE-FOUNDATION.md) documents exact Core pins, permanent effect seams, headless PNG/state export and acceptance limits. [Developer installation](INSTALLATION.md) documents the signed service menu, local connection diagnostics and remaining host acceptance. [Simulator admission](ADMISSION.md) documents the one-simulator rules, [artifact admission](ARTIFACTS.md) documents what a transferred package must prove, [unit execution](EXECUTION.md) documents how an order is checked and its result read, [receipts and evidence](EVIDENCE.md) documents what a finished attempt sends the Studio, [fencing and recovery](RECOVERY.md) documents what ends an attempt's authority and what is settled before new work, [pause, drain and stop](DRAIN.md) documents what someone at the Mac can ask of the Worker's own work, and [acceptance](ACCEPTANCE.md) lists the host checks still owed.

## GitHub CI

The required `test` check runs on pull requests. Documentation-only changes use a Linux
check, while code and test fixtures use the full gate. Merging to `master` no longer starts
another run.

If two pull requests touch the same code or behaviour and one lands before the other has
tested against it, update the second pull request from `master` and wait for its new
`test` result before merging it. If both have already landed, run the full gate on their
combined tree. From this repository, run:

```sh
gh workflow run ci.yml --ref master
```

Open the dispatched CI run in Actions and check that its commit contains both changes
and that `test on demand` passes.

## Repository hosting

GitHub under [Pipe Nightmare](https://github.com/Pipe-Nightmare) is the authoritative
source for Signalbox Core, Control and Worker. The earlier private GitLab repositories
are retained as migration recovery copies. This is a development preview; publication
does not establish live integration, real-host acceptance or release readiness.
