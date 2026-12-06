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
