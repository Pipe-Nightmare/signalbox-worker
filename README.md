<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/signalbox-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/brand/signalbox-light.png">
  <img src="docs/brand/signalbox-light.png" alt="Signalbox routed S logo" width="112" height="112">
</picture>

# Signalbox Worker

**Put another Mac to work.**

A quiet menu bar app for Signalbox’s remote test workers.

<p>
    <img src="https://img.shields.io/badge/SwiftUI-native-0A84FF?style=flat-square&amp;labelColor=24292f" alt="SwiftUI native">
    <img src="https://img.shields.io/badge/macOS-14%2B-59636e?style=flat-square&amp;labelColor=24292f" alt="macOS 14 and later">
    <img src="https://img.shields.io/badge/status-in%20development-8064b8?style=flat-square&amp;labelColor=24292f" alt="Status: in development">
</p>

[Documentation](docs/README.md) · [Design](SPEC.md) · [Roadmap](ROADMAP.md)

</div>

---

Worker is being built to run the controller’s prebuilt simulator tests on another Mac. The controller owns the build and final result; the worker contributes execution capacity.

- **Stay out of the way** — a native menu and a separate background service.
- **Pair deliberately** — explicit approval and pinned machine identities.
- **Return evidence** — a designed path from assigned tests to verifiable results.

### Development preview

The menu app, signed service and pairing foundations are implemented. Real two-Mac pairing and remote execution remain in development.
Setup, implementation notes and current limitations live in the [documentation](docs/README.md).

The preserved readiness candidate remains open pending approved backend activation and its default native demonstration. [Readiness handoff](docs/READINESS.md) records its permanent fixtures, native exports and acceptance limits.

---

<p align="center">
  <sub>PART OF SIGNALBOX</sub><br>
  <a href="https://github.com/Pipe-Nightmare/signalbox-core">Core</a> · <a href="https://github.com/Pipe-Nightmare/signalbox-control">Control</a> · <a href="https://github.com/Pipe-Nightmare/signalbox-worker"><strong>Worker</strong></a>
</p>
