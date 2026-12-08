# Signalbox Worker — Decisions

No open product decision is required to begin the contract-backed walking skeleton. This file records supplied direction without inventing quotes or approvals.

## D-01 · Where does execution authority live? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** From the requested native fleet design and Signalbox repository split, the Studio Control service retains queue and aggregate-verdict authority; Worker receives immutable artifacts and executes eligible simulator partitions through local owned-resource admission. The initial 16 GB laptop contributes one simulator globally, including local unmanaged use.

Independent laptop merge runners, remote compilation and a shared shell endpoint are outside the supplied design because they would move authority or build ownership away from the Studio. This records task direction, not an independently solicited user ruling. Source: `SPEC.md#authority-and-references` and `docs/INTEGRATION.md`.

## D-02 · Does a fixture or test pass accept the product? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** From the native fleet review and rollout contract, fixtures, implementation checks, real-unit acceptance, whole-gate acceptance, native lifecycle and Greg’s visual first look are separate records. Unit acceptance precedes remote simulator UI enablement.

Treating model tests or agent inspection as human visual approval is excluded by that contract; none of these acceptances has occurred. No direct user quotation is claimed here.

## D-03 · Where is the public project hosted? — RESOLVED

**RESOLVED 2026-12-06 by Greg:** move Signalbox from GitLab to public GitHub
repositories owned by Pipe Nightmare (`Pipe-Nightmare`). Preserve the three repository
owners and their existing histories. GitHub becomes authoritative; the private GitLab
repositories remain recovery copies. Local Git operations use the authorised SSH account.
This supersedes the earlier private-hosting direction without changing construction,
verification, installation or product-acceptance requirements.
## D-04 · May the Worker's pinned lease-producer digest move to the current tooling checkout? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: "Yes, re-pin it" — the recommended option. Re-pin to the current script digest once the producer's schema 1 / API 1 output is confirmed unchanged, then re-run the full gate and the default-root export. Confirmed the same day: `observe_resources` is byte-identical between claude-config `a323e52` and `9ce89dc`, and the two producers return the same worker observation apart from timestamps and `source_sha256`. The new pin is `94532e4f67565fb6210b1248b28c421ec40f3f1e531a6abdff20c9a3a5e166d2` at claude-config `9ce89dc892f865b2c068b54a815b33e01c944a1f`.**
>
> **What was rejected and why.** Keeping the pin at `a323e52` was rejected because the default backend could then report occupancy only from a dedicated checkout still carrying that exact script. Replacing the pin with a declared API version alone was rejected because it drops the digest check; the Worker keeps refusing a producer it has not been pinned to, so any later change to that script needs a fresh re-pin.

**What it blocks:** `S-04` — the default-backend readiness export cannot show simulator occupancy until the Worker accepts the tooling checkout's current lease script.
The Worker refuses to read simulator occupancy unless the lease script in the active private tooling checkout matches one pinned SHA-256 (`ac595f33…`, claude-config `a323e52`). That checkout's script has since changed (admission API, `9ce89dc`), so the default export shows "Lease observation unavailable" and "Occupancy unknown". Re-pinning accepts the newer script as the trusted producer; leaving the pin keeps the stricter check but the default backend can never report occupancy.
Options:
- **(Recommended — the loop's proposal, not a ruling)** Re-pin to the current script digest after a reviewer confirms the producer's schema 1 / API 1 output is unchanged, then re-run the full gate and the default-root export.
- Keep the pin at `a323e52` and require a tooling checkout that still carries that exact script (for example a dedicated owned checkout as the default root).
- Replace the pin with a declared compatible API version only, dropping the digest check.
Context: S-04 candidate `slice/04-readiness` passes the full gate (46 tests, exit 0) on `02668bf`. Even with a matching pin, production has no approved Worker enrollment identity, so readiness would still report blocked with "machine/session identity unavailable"; that is intended. Evidence: `~/.claude/runs/signalbox-worker/S-04/default-root-local.{png,json}`.

## D-05 · How should the public Worker depend on the private unit-execution adapter? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: Option 1: the tooling repository gives the adapter a command-line front, and the Worker starts it as a child process pinned by exact digest, as it already does the lease script (D-04). The public project keeps building alone and refuses an adapter it has not been pinned to. (Greg picked "Launch it as a pinned helper (Recommended)" when asked on 2026-12-08.).**
>
> **What was rejected and why.** A local path reference to the private package: a fresh public clone could no longer resolve its packages, and the public project file would name a private layout. Publishing the adapter as its own package: it would make the verifiers execution sources public, and the adapter must first stop finding its scripts from its own source location.

**What it blocks:** the unsliced F-04 construction in `ROADMAP-LINKS.md` (binding the Worker's execution seam to the verifier's adapter) and, through it, real-unit acceptance. It does not block S-08 to S-10, which build against the seam.
The Worker can run a real test partition only by calling the verifier's execution adapter, which is private tooling, while this repository is public; the way the two are joined decides whether a fresh public clone still builds on its own and whether private code or a private layout becomes part of the public project.
Options:
- **(Recommended — the loop's proposal, not a ruling)** The tooling repository gives the adapter a command-line front, and the Worker starts it as a child process pinned by exact digest, as it already does the lease script (D-04). The public project keeps building alone and refuses an adapter it has not been pinned to. Costs one tooling item plus a small binding here.
- Reference the private package from the Worker project by a home-relative local path at a pinned revision. The smallest change; a fresh public clone can then no longer resolve its packages, and the public project file names a private layout.
- Publish the adapter as its own pinned package repository and depend on it as the Worker depends on Core. Makes the verifier's execution sources public, and the adapter must first stop finding its scripts from its own source location.
Context: S-07 landed the native owner and a seam that mirrors the adapter's public API one for one (`docs/EXECUTION.md`), exercised with recorded invocations only. The adapter is `claude-config` `139fd6bc45b5f636f18ee4742d6ce024a5e32b89`, `scripts/PreparedArtifacts`: a Swift library with no command-line entry that locates its scripts from its source path. Whatever is ruled, a real run also waits on three things that are not rulings: a Core contract delivering an order's trusted parts, relocation evidence from the prepared-product producer (the adapter refuses a remote location without it), and the adapter's own descriptors with a one-simulator enrolment on the host. Evidence: `~/.claude/runs/signalbox-worker/S-07/`.
