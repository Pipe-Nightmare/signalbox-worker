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

## D-06 · Should the Worker's menu use the Studio app's colours? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: yes, the Worker's menu takes the Studio app's palette. In the run's tracking session he was shown 38 numbered interface improvements for Signalbox and accepted them as a list ("Log all of these as roadmap items, slice them, and arrange the slices into lanes."). Item 38, in the session's wording, is "The same palette in the Worker's menu app (`signalbox-worker`), so the two apps look like one product." The list is recorded in `signalbox-control` `DECISIONS.md` D-07.**
>
> **What was rejected and why.** The system colours the menu uses today are superseded by the item; no reason beyond its words was given. Sharing the colours as code or a package was set aside by the tracking session, not by Greg: the two repositories share no interface code, so this one keeps its own colour sets and its own small palette type, as each already keeps its own copy of the logo (`docs/brand/README.md`), and a test holds its values to a recorded copy of the Studio's. Nothing else on the list is the Worker's: he listed no appearance setting, type scale, layout change or motion for it.

The requirement is in [review and acceptance](SPEC.md#review-and-acceptance). It is roadmap feature F-08 and slice S-16, which waits for the Studio's own palette to land (`signalbox-control:S-26`). F-08's acceptance is Greg's own look and is pending.

## D-07 · Should the Worker's states be coloured, as the Studio's slots are? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: Option 1, the recommended one: colour the one simulator place and the states that stop work. A held place gets a small filled yellow mark behind its symbol and a free place the same mark hollow, a Studio tile in miniature; unknown occupancy, stale contact and a blocker that stops new work take the unconfirmed, stale and needs-attention colours. Results (passed, failed, refused) stay neutral. Greg chose this option in a question dialog in the run's tracking session on 2026-12-09; it was a pick among the listed options, not words he typed.**
>
> **What was rejected and why.** Colouring only the simulator place (held, free and unknown), the smaller slice, was not chosen: stale contact and the blockers that stop new work would have stayed neutral. Colouring nothing was not chosen: the Worker would have shared only the Studio's surface, text and hairlines, its status colours would have stayed in the catalogue unused, and after S-16 the yellow would have appeared only in the logo.

**What it blocks:** the unsliced F-08 construction in `ROADMAP-LINKS.md` (status colours on the Worker's states). It does not block S-16, which gives the menu the Studio's surface, text and hairline colours.
The Studio paints a held slot yellow and gives unconfirmed, stale and needs-attention their own colours, but the Worker's menu colours no state today: each is a symbol and words in the text colour. Item 38 asks for the same palette and does not say whether the Worker's states should start to be coloured, so once S-16 lands the yellow appears only in the logo. Colouring them makes the two apps look more alike; it also gives colour a meaning in the Worker that nobody has drawn or seen.
Options:
- **(Recommended — the loop's proposal, not a ruling)** Colour the one simulator place and the states that stop work. A held place gets a small filled yellow mark behind its symbol and a free place the same mark hollow, a Studio tile in miniature; unknown occupancy, stale contact and a blocker that stops new work take the unconfirmed, stale and needs-attention colours. Results (passed, failed, refused) stay neutral. One further slice.
- Colour only the simulator place: held, free and unknown. Every other line stays neutral. A smaller slice.
- Colour nothing. The Worker shares the Studio's surface, text and hairlines only, and its six status colours stay in the catalogue unused. No further work.
Context: the yellow cannot simply tint a symbol. The brand yellow `#FFD400` on a white surface is about 1.4 to 1, close to unreadable, which is why the first two options draw a filled mark. The Studio met the same question for its own queues and inspector, which already had colours to convert: the brief of `signalbox-control:S-38` says "Add no new meaning". Whatever is ruled, every Worker state keeps its symbol and its words, and Greg's own look at the captures remains F-08's acceptance.

The ruling is slice S-17 under roadmap feature F-08, cut on 2026-12-09; it waits for S-16, which waits for `signalbox-control:S-26` (landed 2026-12-09). The landed Studio role is named `attention`; "needs-attention" above is that role. F-08's acceptance is still Greg's own look and is pending.
## D-08 · How is a translated label joined to its value? — UNATTENDED AGENT DECISION, open to Greg — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made while fixing B-10. Not Greg's ruling: an unattended run chose the smallest reversible option and records it here for him to keep or overturn.** Every line that puts a translated label before its value ("Simulators reserved: 1", "Failed: 1", "Available storage: 50 GB", and a row's spoken label and value) is one translated template, `"%1$@: %2$@"` (`WorkerStrings.labelled`), in all five locales: `"%1$@ : %2$@"` in French, `"%1$@：%2$@"` with the full-width colon in Japanese, and the English form in Spanish and German.
Context: B-10 found such lines in `AdmissionView.swift`, `AttemptDetailView.swift`, `ArtifactView.swift` and `WorkerSettingsView.swift`: eighteen with a number and twelve with a word or identifier, each joining the label, an English `": "` and the value, so French lost the space it puts before a colon, Japanese got a half-width colon, and no translator could move the value. Its next action asked for a choice between leaving them as they are and one format key per line and language.
Options:
- Leave the lines as they are and keep S-23's narrow scan. No work, but French and Japanese stay wrongly punctuated.
- One format key per line and language ("Simulators reserved: %lld" and about twenty-five more). Each translator can reorder each line; about 130 new catalogue values, each of which repeats a label that is already translated.
- **(Chosen)** One template for every label-and-value line. One catalogue key in five locales fixes both faults for every line at once; the template's translator sets the colon, its spacing and whether the value comes first. It is the shape `signalbox-control` already uses for the same purpose (`freshness.label`, `"%1$@: %2$@"`, with the same French and Japanese forms).
Reasons: it fixes what B-10 found with the least new translation, follows the sibling repository's precedent, and is reversible: a line that needs its own word order can later get its own key without touching the others.
Consequences: `InterfaceStateTests.noSentenceIsJoinedFromAWordAColonAndANumber` now refuses a label joined to a number with `": "` anywhere in `Apps/Worker`, and any `": "` join in the four views above. Lines in other views that join a label to a word or identifier with `": "` (`PairingView.swift`, `ReadinessView.swift`, `SimulatorPlaceView.swift`, `WorkerControls.swift`) were outside B-10's files and are unchanged. English text is unchanged everywhere.
Affected items: B-10.
Reconsider if a language needs a particular label after its value or inflected by it, if a value needs a plural the label must agree with, or if Greg prefers one key per line.
## D-09 · Should the child-process tests' deadlines allow for a loaded host, or must the gate run only on a quiet one? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while fixing B-11. Not Greg's ruling: an unattended run chose the smallest reversible option and records it here for him to keep or overturn.** The tests' deadlines allow for a loaded host. A wait a test expects to succeed is given 60 seconds (`patience`), which costs nothing when the child answers and runs out only when something is really wrong. A bound whose running out is what a test checks stays short. Where one bound is both, because a stand-in must say what it started before the bound it is meant to pass (the process runner's stopped and stubborn runs) or because a grace is both the wait for a group to leave and the time before a group that ignores the polite signal is killed (the runner's and the inspector's `grace`), it is 5 seconds (`leaving`). No product deadline changes, and nothing changes in `heavy` or in `test/run.sh`.
Context: B-11 found the full gate failing on unchanged `master` while other sessions held this 10-core Mac at load averages of 16 to 31: 8 tests at `4498536` and the same kind in two runs of the B-10 tree, while the same five suites passed alone. Every failure was a fixed deadline in a test running out before a child process had done its part: the lease tests' 5-second `shell` default (the production-launch test also used it at `4498536`; B-09 later gave it the 30-second production default), the stand-in adapter's 10-second line wait and 5-second exit grace, the recovery stand-in's 2-second wait for its own group and 3-second `settles`, and the process runner's 0.5-second bounds, which the stand-in had to beat to print what it started, and its 2-second grace for the log to be drained. The production deadlines these tests exercise are 30 seconds for a lease reply, 600 seconds for an adapter line and 60 seconds for a simulator stop. A temporary probe in one run found no handler installed for `SIGCHLD`, `SIGPIPE`, `SIGALRM` or `SIGURG` in the test process, so an interrupted wait mistaken for its deadline is not the cause. The probe was removed before the commit.
Options:
- Run the gate only on a quiet host. Rejected: nothing in this repository can enforce it, GitHub's shared runners are not quiet either, and a gate that a busy machine fails tells nobody anything about the product.
- Make `heavy` count load from processes outside its leases, so a gate waits for a quiet machine. Rejected for this repository: `heavy` is the maintainer's own tooling, outside it, and waiting for quiet could hold a gate for hours while other sessions keep the machine busy. That remains Greg's to raise there.
- **(Chosen)** Give the waits that should succeed room for a loaded host, and keep short only the bounds that a test means to run out.
Reasons: it is the only option this repository can carry out by itself, it fixes every failure B-11 recorded without touching product code, and it is reversible line by line. A generous wait slows only a run that is already failing.
Consequences: a quiet run of `UnitExecutionTests.theProcessRunnerStopsItsOwnGroupAndKeepsTheLog` takes about 15 seconds instead of about 2, because the stopped and stubborn runs now last 5 seconds each and the stubborn one is given 5 seconds to ignore the polite signal; `RecoveryTests.onlyTheRecordedProcessLeadingItsOwnGroupIsEverSignalled` takes about 5.5 seconds instead of about 1 for the same reason. A genuinely broken child now fails its test after up to 60 seconds instead of 5 or 10. The recovery stand-in now signals the process it started only while that process has not been collected, so a stand-in that fails its own checks can no longer signal a number that another test's process has taken.
Affected items: B-11. The files changed are `Tests/WorkerTests/AdmissionTests.swift`, `UnitExecutorChildTests.swift`, `RecoveryTests.swift` and `UnitExecutionTests.swift`.
Reconsider if a test in these suites still fails on a loaded host after waiting 60 seconds or after its 5-second bound, if another suite fails the same way (`LifetimeLockTests.aJournalClosedWhileAChildIsStillBeingStartedIsOpenedAgainAtOnce` failed once in the B-10 runs and is outside B-11), if a production deadline turns out to be what runs out, or if Greg prefers the gate to wait for a quiet machine.
