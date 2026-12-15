# Signalbox Worker — Integration ownership

S-01 originally used Core S-07. [Dependencies.json](../Dependencies.json) tracks the current Xcode pin. S-01 uses Core’s presentation contract; S-02 adds the signed local per-user lifecycle and W0 foundation freeze in NATIVE-FOUNDATION.md. Pairing/execution runtime entries remain planned. This cut implements none of the original umbrella S-68–S-83 in `claude-config`; it assigns component owners without striking or rewriting those rows. The canonical architecture is [core’s architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md). Original specification provenance is in [SPEC.md](../SPEC.md#authority-and-references).

## Dependency order

1. `signalbox-core:S-01` provides deterministic fixture transcript and clock/root/process/transport/executor seams; S-02 correlated identities/snapshots; S-03 framed operations, pairing trust and capabilities; S-04 artifact/eligibility; S-05 authority/recovery; S-06 receipt/completeness; S-07 presentation; S-08 compatibility corpus.
2. Worker S-01 builds locally against core S-01/S-02/S-07 and a fake controller. Control can independently build its native local observer against those contracts. No real paired-service acceptance is needed to bootstrap either consumer. Fakes remain permanent test seams and never become implicit production dispatch.
3. Worker S-03 and Control’s paired service endpoint then prove real outbound mutual TLS; Worker S-04/S-05 need landed `claude-config` authoritative observation/admission adapter contracts. Its mature lease policy stays there, not duplicated in Swift.
4. Worker S-06/S-07/S-08 require core manifest/attempt/result contracts and the landed Control artifact/receipt endpoints plus `claude-config` test-without-building/result adapters for real execution. Fixture construction and paired acceptance are distinct.
5. Worker S-09/S-10 pair with Control’s journaled epoch/generation invalidation and recovery. Real accepted unit and complete local+remote gate evidence precede S-11 simulator UI enablement through the proven local UI adapter.
6. Native review S-12 and signed real-host rollout S-13 retain visual, lifecycle, gate and physical-host acceptance separately. They create no release submission.

At implementation, resolve sibling paths from the registered final layout and record exact dependency commits in the work’s evidence. A semantic prerequisite above is not a claim that its source or endpoint exists today. Consult the sibling SLICES files then; do not fabricate Control local IDs before its cut is finalized. Core’s aggregate consumer acceptance is never a prerequisite for its own contracts or a consumer’s local skeleton. Unaccepted real-host work remains explicit in ROADMAP-LINKS.md.

## Original umbrella ownership

| Umbrella slice | Worker contribution | Other required owners |
|---|---|---|
| S-68 — Native Studio card | S-01 fixture menu follows shared presentation contract | Control native observer; core S-01/S-02/S-07; claude-config pure collectors |
| S-69 — Exact work identity | S-01, S-07, S-08 retain supplied identity | core S-02; Control; claude-config run-envelope adapters |
| S-70 — Slots and queues | S-04, S-05 local readiness and one-slot admission | Control pools/queues; core S-02/S-03; claude-config lease adapters |
| S-71 — Physical device status | No remote physical execution; S-11 rejects it | Control read-only attached-device view; claude-config device observation |
| S-72 — Persistent observation | S-02 per-user Worker lifecycle | Control service lifecycle; core contracts |
| S-73 — Secure enrolled client | S-03 pairing/outbound transport | Control endpoint; core S-03 trust/wire models |
| S-74 — One execution place | S-04, S-05, S-10 readiness/admission/drain | Control eligibility; core S-03; claude-config local authoritative admission |
| S-75 — Exact artifact | S-06 receiver/cache | Control sender; core S-04; claude-config packaging |
| S-76 — Remote unit outcome | S-07 executor, S-08 receipts; real-unit acceptance separate | Control dispatch; core S-04/S-05/S-06; claude-config executor/extractor |
| S-77 — Studio verdict | S-08 supplies evidence only | Control validation; core S-06; claude-config whole-gate/landing owner |
| S-78 — Fence lost attempts | S-09 owned cleanup/reconciliation | Control epoch/journal/reassignment; core S-05; claude-config integration |
| S-79 — Simulator UI phase two | S-11, only after accepted real unit and paired gate | Control opt-in; core S-04; claude-config Worker-local UI gate adapter |
| S-80 — Live machines | S-04 ordered heartbeat and UI freshness | Control source/render model; core S-02/S-07; pure observers |
| S-81 — Queue-to-proof details | S-08 evidence detail | Control filters/attempt graph; core S-02/S-06/S-07; queue provenance |
| S-82 — Native first look | S-12 Worker capture/refinement and separate Greg approval | Control native capture/review; core S-07 fixture projections |
| S-83 — Install and retire safely | S-10 drain, S-13 real-host lifecycle/rollout | Control rollout, all landed shared/adapter prerequisites and own gate proofs |

## Acceptance records

No acceptance exists yet. Future `docs/ACCEPTANCE.md` records real Studio and MacBook identities/toolchains, exact core/Control/adapter/candidate revisions, manifest hashes and attempts. It must distinguish fixture checks, real unit, complete gate, failure recovery, one-slot/unmanaged competition, simulator UI, lifecycle and native visual approval. Only the existing Studio queue owner proves remote landing. No Worker partition issues a whole-run stamp.

This is an internal `tool_repos` subject. App Store, Firebase, IAP, marketing, PortfolioKit and public release enrollment are not dependencies. No implementation, helper installation, runtime permission change or external publication is authorized by planning these rows.

## Lane and integration handoffs

[LANES.md](../LANES.md) assigns W0 foundation/shared-file integration/rollout (S-01, S-02, S-13), W1 serial Worker flow (S-03–S-10), W2 simulator UI (S-11), and W3 native review (S-12). It defines the exact leaf-file ownership, frozen app/service entry points, project/catalogue/test seams and documentation/tracker integration windows. Read it before claiming a row.

W2/W3 overlap is conditional on the S-10 interface freeze, W1’s native-view handoff and truly disjoint leaf edits; every shared-file change is integrated serially by W0. Otherwise run them serially. A free lane never bypasses a qualified core/Control/claude-config prerequisite or S-11’s real-unit/whole-gate acceptance. The handoff records actual landed dependency revisions, not a declaration that future endpoints already exist.

## Paired construction

The service and Studio can each replay the landed Core protocol against a stand-in before a live peer exists. Record exact revisions before the pilot. A replay proves only the local endpoint.

| Worker | Required Core contract | Live peer in signalbox-control |
|---|---|---|
| S-28 enrolled observation | Existing readiness and admission | S-92 paired readiness |
| S-33 controller authority | signalbox-core:S-09 | S-94 orders and S-97 recovery |
| S-34 package receiver | signalbox-core:S-10 | S-93 transfer |
| S-35 unit order | signalbox-core:S-11 | S-94 dispatch |
| S-36 receipt transport | signalbox-core:S-12 | S-95 collection and S-96 verifier handoff |

Worker S-43 through S-46 own the [installed readiness handoff](slices/v1.0.0/S-46.md). Control S-109 consumes the S-45 owner contract. The real gate remains downstream.

Before the real unit pilot in signalbox-control:S-12, require enrolled hosts, the service routes and local controls (S-28 and S-31 through S-39 including dependencies), the matching Studio endpoints and explicit opt-in. Record the active pinned lease and executor scripts, prepared engine and producer relocation evidence. Keep private adapter work with claude-config. S-11 still needs actual unit and complete paired gate evidence plus the local UI adapter. S-13 remains the final signed rollout. Neither a fixture nor an inspected render records human or host acceptance.

## Verification observations

Use the existing paired routes above. These are external prerequisites for the [parked records](slices/parked/).
A planning merge supplies no types. Before integrating S-40, W0 verifies that the exact Core
revision is on fetched master and contains implemented signalbox-core:S-13 through S-16.
Pin it in Dependencies.json, the Xcode project and Package.resolved. Run Core’s ObservationsV1
corpus at its recorded clock against expected.json and keep ContractV1 unchanged. Record the
dependency commit, corpus revision, negotiated minors and actual replay output separately.
Repeat the compatibility check on any later pin change. Block on missing or incompatible data.

| Worker producer | Required Core implementation | Paired consumer |
|---|---|---|
| S-40 after S-28 enrolment | signalbox-core:S-13 projects the existing readiness frame | signalbox-control:S-92 readiness feeding v1.2.0 capacity |
| S-41 after S-32 process identity, S-33 authority and S-35/S-36 order and receipt | signalbox-core:S-14 adds ordered progress for S-11 orders | signalbox-control:S-94 dispatch with explicit progress support |
| S-42 after S-37 settlement | signalbox-core:S-12 receipts feed signalbox-core:S-15 evidence | signalbox-control:S-95 collection, S-96 verification and S-97 recovery |

Exercise each service path with signalbox-core:S-16 cases and a recorded peer first. Control v1.2.0
(from S-99) can replay independently. For live evidence require the opted-in paired pilot prerequisites
above, both verified pins, matching operations and the landed Control observation receiver. Compare
the same attempt on both ends across a dropped update and a reconnect. Record redacted evidence
in [acceptance](ACCEPTANCE.md) separately from local replay. Preserve the signed rollout,
real-unit and whole-gate requirements. No observation enables remote UI or changes dispatch.
