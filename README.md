# Signalbox Worker

Signalbox Worker lets another Mac execute the Studio’s already-built simulator tests while the Studio keeps control of the gate and landing.

This is an internal native macOS menu bar app and per-user background service, planned for Greg’s 16 GB MacBook Pro first. The application is not implemented or installed. No remote execution, visual design, lifecycle or real-host acceptance is complete.

- [Specification](SPEC.md) defines the Worker’s boundaries.
- [Roadmap](ROADMAP.md) and [slices](SLICES.md) plan v1.0.0; [feature links](ROADMAP-LINKS.md) retain pending acceptance.
- [Integration ownership](docs/INTEGRATION.md) maps the original fleet plan and cross-repository prerequisites.
- [Agent guidance](CLAUDE.md), [issues](ISSUES.md), [standards backlog](FIX-BACKLOG.md) and [decisions](DECISIONS.md) keep construction separate from approval.

Shared contracts and the canonical three-repository architecture live in [signalbox-core](../signalbox-core/docs/ARCHITECTURE.md). [signalbox-control](../signalbox-control) owns the Studio service and native dashboard. The mature Python/shell lease and verifier adapters stay in `claude-config`.

There is no executable, package manifest, test entry point or CI configuration yet. Proposed source paths in these documents describe future construction. The first implementation slice must establish meaningful tests and the canonical native launcher; no placeholder test pass is claimed here.
