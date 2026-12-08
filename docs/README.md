# Signalbox Worker documentation

A quiet menu bar app for Signalbox’s remote test workers.

## Start here

| Guide | What it covers |
| --- | --- |
| [Brand artwork](brand/README.md) | Approved light and dark logo masters. |
| [Development guide](DEVELOPMENT.md) | Setup requirements, commands and current implementation. |
| [Native foundation](NATIVE-FOUNDATION.md) | Fixture rendering, test seams and dependency ownership. |
| [Developer installation](INSTALLATION.md) | Signed service setup and local diagnostics. |
| [Readiness](READINESS.md) | What the Worker observes before it may take work. |
| [Simulator admission](ADMISSION.md) | How requests wait for the one simulator. |
| [Artifact admission](ARTIFACTS.md) | How a transferred test package earns a place in the cache. |
| [Unit execution](EXECUTION.md) | How one ordered unit partition is checked, run once and read back. |
| [Receipts and evidence](EVIDENCE.md) | What a finished attempt sends the Studio, and what is kept when sending fails. |
| [Fencing and recovery](RECOVERY.md) | What ends an attempt's authority, and what is settled before new work. |
| [Pause, drain and stop](DRAIN.md) | What someone at this Mac can ask of the Worker's own work. |
| [First-look review](REVIEW.md) | The labelled pictures of every native state, and where Greg's answer goes. |
| [Acceptance](ACCEPTANCE.md) | Real-host checks still owed. |
| [Integration map](INTEGRATION.md) | Component ownership and dependencies. |
| [Contributing](CONTRIBUTING.md) | Reports, focused changes and verification evidence. |
| [Security](SECURITY.md) | Private vulnerability reporting. |

The complete system design lives in [Signalbox Core’s architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md).

## Plans and project records

[Specification](../SPEC.md) · [Roadmap](../ROADMAP.md) · [Slices](../SLICES.md) ·
[Feature coverage](../ROADMAP-LINKS.md) · [Lane ownership](../LANES.md) ·
[Decisions](../DECISIONS.md) · [Known issues](../ISSUES.md) ·
[Standards backlog](../FIX-BACKLOG.md) · [Agent instructions](../CLAUDE.md)

Implementation, automated checks, real-host evidence and human acceptance are recorded
separately. The current development preview is not a released, accepted two-Mac system.

## The Signalbox family

- [Core](https://github.com/Pipe-Nightmare/signalbox-core) — shared contracts and pure state.
- [Control](https://github.com/Pipe-Nightmare/signalbox-control) — the native controller and dashboard.
- [Worker](https://github.com/Pipe-Nightmare/signalbox-worker) — the native worker menu and background service.
