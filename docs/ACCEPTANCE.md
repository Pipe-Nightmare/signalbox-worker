# Signalbox Worker acceptance

No acceptance has happened. The only real-host observations so far are S-46's
[MacBook readiness record](#paired-macbook-readiness-s-46); it ticks no checklist item.

This file holds the checks that only a real Mac, a real paired Studio or Greg can
settle, with the dependency identities they must be run against. Construction evidence
(fixtures, replayed transcripts, app-hosted tests, headless captures) never ticks a box
here. W0 integrates the remaining sections at rollout (S-13).

## Paired MacBook readiness (S-46)

Observed on 2026-12-15 on the paired MacBook (host `bddad9ee` on the Studio's card) against the live
Studio Control, by S-46. Under [D-13](decisions/D-13.md) (Greg, 2026-12-15) S-46 closes on what the Worker
can show: enrolled, linked with every report under 30 seconds old through the ten-minute observation,
and one authoritative place with its lease observed. The compatible requirements answer belongs to
`signalbox-control:S-111`, which reuses this evidence. The steps are in [installation](INSTALLATION.md#macbook-activation-s-46). Raw
samples and records are kept on the Studio under
`~/BuildDrive/evidence/mvp-20261215/signalbox-worker/S-46/`. Identifiers that name the Mac are kept
there, not here. This record ticks no checklist item below.

| What | Identity |
|---|---|
| Worker | first `signalbox-worker` `d18a3f5` (S-44, S-45, B-14); from 18:32 UTC the B-15 fix, `fix/b15-report-clock` `6e84a9c` (tree `127034ba`), landed as `a36b5de` (pull request #53). Built on the Studio, Apple Development signed; designated requirements of app and service identical to the replaced build each time |
| Installed app | `d18a3f5`: `Signalbox Worker` SHA-256 `96d1f1cfa85522f654dd80ea6ba221bfc3b6eb1e763f8fdd23c9c36666deae59`; `SignalboxWorkerService` SHA-256 `b1d5dda40e0ed3f75ac065f34c983f8f85b332ab43487214507a4a415e7e2b2b`. B-15 build: `Signalbox Worker` `abe74fc57ce90f2498887b702701c3fd3cf7315c8e9ab5a6c9d503f13325dbea`; `SignalboxWorkerService` `68d4ae54916afa5e0b3ae716ed9f4c6cb7ee2a306353799452362594d5f4a27e` |
| Core | `signalbox-core` `c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b` (the worktree's resolved pin) |
| Tooling on the MacBook | `claude-config` `8980eb8`; `scripts/simulator-lease.py` `396a9735…`, `scripts/worker-unit-executor.py` `9b10a65a…`, both the pinned digests |
| Prepared engine on the MacBook | closure `2d17e6a1fe5f46c4…`, engine SHA-256 `a34e6943947bc0aa39453150931be1dcc224872dddf932f966ffb129c1d8388e` |
| Studio Control | the running `Signalbox Control Development.app` (started 2026-12-11 11:01), executable SHA-256 `55b0b006a44e60c715686836574bea33debe1339cddb213eb07b12869aecf40f` |
| Rollback | the replaced app and both preference domains, kept on the MacBook in `~/BuildDrive/evidence/signalbox-s46-preinstall-20261215/` and, for the B-15 build, `~/BuildDrive/evidence/signalbox-s46-close2-preinstall-20261215/` |

Re-pinned on the MacBook on 2026-12-15 for [B-16](issues/B-16.md), after the S-46 observation above: `~/.claude` fast-forwarded to `claude-config` `14cae2d` (launcher `scripts/worker-unit-executor.py` `da3a0431…`, the pinned digest), engine prepared for closure `f9b5083b8234b09b…` (engine SHA-256 `21da2b9f…`), and the `724dc23` Worker installed (`Signalbox Worker` `42e0a99a686857db9af3a03bd89fce109e06921c1a2fe1f28962cfac55b6b1b5`; `SignalboxWorkerService` `b41e407fe65fa28f7447d86b7e1d8ee7ae418b3f4b7c8bd698ce7ac3a332c210`; designated requirements identical to the replaced build). `--service renew` answered `renewed`; `enrolment` reads `enrolled` and the Studio card `linked`. `claude-config` S-107 then found the installed adapter takes this service as its only owner. Rollback: `~/BuildDrive/evidence/signalbox-repin-preinstall-20261215/` on the MacBook. Evidence on the Studio: `~/BuildDrive/evidence/mvp-20261215/signalbox-worker/REPIN/finish-2/`.

Observed:

- [x] The swap kept the pairing: `--service stop` at 18:11:01 UTC, `--service install` and `probe`
      connected by 18:11:10, and the Studio's card read `linked` again within seconds. No re-pair.
- [x] Owner policy: `~/.claude/build-lease.conf` holds exactly `simulator_slots=1`, mode `0600`.
- [x] Enrolment: `--service enrolment` read `notEnrolled`, `--service enrol` answered `enrolled`, a
      second `enrol` answered `unchanged`. Three records, each `0600`; the execution record names the
      installed service's SHA-256 above. `--service permission` reads `none`: no unit permission is held.
- [x] One authoritative place, lease observed: before enrolment the Studio's card blocked on
      `leaseUnavailable` and `requirementsUnknown`; within ten seconds after it only `requirementsUnknown`
      remained. The card shows one simulator place, power `external`. The read-only
      `verification-fleet.py --mode worker` on the MacBook reads configured capacity 1 from that policy
      (it read "capacity configuration unavailable" under S-43).
- [x] Link held for ten minutes: 565 one-second samples of the Studio's live link state from 18:12:31
      to 18:22:30 UTC all read `linked`, with no `link.refused.silent`.
- [x] Closing the menu app (`SIGTERM` to the menu process, at about 18:12:45) left the service running with the
      same process and session; `probe` still connected, and the menu was opened again from the new build.

- [x] **Every report under 30 seconds old for ten minutes, on the B-15 build.** The first observation
      (`d18a3f5`, 18:12:31 to 18:22:30) peaked at 2 to 9 s most of the time but reached 30 to 32 s once
      (18:17:20–22), when the card read `stale`; one observation had taken about 26 s, 18.5 of them in
      `simctl list runtimes` ([B-15](issues/B-15.md)). After the B-15 build was installed and the owner
      records renewed (`--service renew` answered `renewed`; `enrolment` reads `enrolled`, the execution
      record names the new service), 553 one-second samples from 18:33:25 to 18:43:24 UTC on external
      power all read `linked` and `setupBlocked` on `requirementsUnknown` alone, with one simulator place;
      the report age was 0 to 9 s (0–3 s in 511 samples) and no `link.refused.silent` appeared. No
      observation in that window took more than about 4 s, so the fix's long-observation path was proved
      by its test, not by the host.

Not met, owned elsewhere:

- [ ] **A compatible requirements message answered.** Not observed: the running Studio Control holds
      no prepared product, so it reports `requirementsSent: false` and sends none. Its caller is
      `signalbox-control` S-108 (open pull request #138), which needs a verifier-exported product, and
      sending through the live route is `signalbox-control` S-111. Under [D-13](decisions/D-13.md) this
      is S-111's to show, not S-46's. No fixture or replayed requirement was counted.

Mismatches, recorded separately:

- One `worker.reject.eventRejected` was in the Studio's last 64 pairing events when sampling
      began, left over from the reinstall; it rolled out by 18:15:36 and none followed. Its cause is not
      known; a reply superseded by the relink is one possibility. During the second observation the ring held
      only `pairing.accepted`.

## Admission checklist (F-03, constructed by S-05)

Run against the installed signed Worker on the enrolled MacBook, paired with the real
Studio controller. Record the date, host, Worker commit and the evidence path beside
each item when it is observed.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core admission contract | `signalbox-core` `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (protocol 1.2) |
| Lease script | `claude-config` `8980eb8986f345fbf4f10a272e82b7bc41b8f12e`, `scripts/simulator-lease.py` SHA-256 `396a97357bdc76ff6f2f56679d20184d7fd20ad82319a5c02352df46ea5f140d` (B-29; S-43's `a19e7211…` before) |
| Host enrolment | Created on the MacBook on 2026-12-15 by S-46 with the service's own setup (`--service enrol`, S-44) from a build of `d18a3f5`, beside the owner's private `simulator_slots=1` policy. See [MacBook readiness](#paired-macbook-readiness-s-46). |

S-43 read the MacBook over SSH on 2026-12-15, without changing it: its `~/.claude` was at
`6067886`, and its `scripts/simulator-lease.py` hashed to the selected
`a19e7211…`, so the producer is compatible once a Worker carrying this pin is installed.
`~/Library/Application Support/Signalbox/` held only `unit-executor/`, with no
`worker-enrollment.json`. Its default-root read-only observation
(`verification-fleet.py --mode worker`) named the selected digest, read the lease state,
inventory and process table, and was blocked only by `capacity configuration unavailable`
(no `simulator_slots=1` policy) and `machine/session identity unavailable`. What remains
there is missing enrolment and policy (S-44), not an incompatible producer. The Worker it
ran then expected `143ad3fa…`, which on its own made it report lease observation
unavailable. The observation is repeated after installation in S-46.

Pending:

- [ ] Host enrolment exists on the MacBook and the service starts its one backend
      child from it; a second service or user on the same Mac is refused.
- [ ] Two real competing requests from the Studio: one is reserved, the other waits
      and shows the same ticket and queue order on every poll until its turn.
- [ ] A simulator booted by hand on the MacBook occupies the capacity: a new request
      waits, and no second simulator is started beside it.
- [ ] A local lease-script job and a controller job share the one place.
- [ ] Stale, unreadable or transitional simulator state refuses new work and gives no
      ticket.
- [ ] Release frees the place only after the owned simulator's shutdown is confirmed;
      an unconfirmed shutdown stays held and visible.
- [ ] A foreign or stale reservation cannot be released or cancelled from this
      Worker, and a restarted service does not release what an earlier one held.
- [ ] No Studio compilation slot or Studio simulator place is taken by a remote
      request, checked on the Studio's own lease status during the run.
- [ ] Waiting and count labels read correctly in the menu in English, Spanish, German,
      French and Japanese.

## Artifact checklist (F-04, constructed by S-06 and S-34)

Run against the installed signed Worker on the enrolled MacBook, receiving a package the
real Studio controller built and prepared. Record the date, host, Worker commit and the
evidence path beside each item when it is observed. Construction used synthetic local
packages only; none of these has been observed.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core artifact contract | `signalbox-core` `21a52e517d7784c2c94d99c7d5a19e3242cf0b11` (manifest, path rules and eligibility policy) |
| Control sender | `signalbox-control` `1ef165511a68fc65a9e1c6e629afc77c773e57c2` (`ArtifactSender`, package of `manifest.json`, `seal.json`, `payload/`) |
| Prepared-product producer | `claude-config` `9975a357cbc1db0c9be42d2d1e289b3c70087142`, `scripts/PreparedArtifacts`. Real paired relocation evidence is pending. |
| Artifact offer and chunk contract | Core 1.4, Control S-93 length-prefixed stream and Worker S-34 receiver. Local replay only. |
| Production cache root | S-29 service storage at BuildDrive/SignalboxWorker/cache. Real host pending. |

Pending:

- [ ] A real Studio-built unit package arrives over the paired connection and is
      admitted; the manifest and provenance hashes shown on the Worker equal the
      Studio's own.
- [ ] The admitted object on the MacBook is the declared tree: executable modes,
      symbolic links and signature resources intact, nothing writable.
- [ ] The Studio's relocation evidence for that exact manifest is present; a package
      without it is refused and stays local.
- [ ] A package built with another Xcode build, runtime or architecture is refused with
      the toolchain reason and leaves nothing in the cache.
- [ ] A transfer interrupted by sleep, link loss or a service restart leaves no object
      and no usable partial content; the next offer starts clean.
- [ ] Control traffic and heartbeats keep flowing during a transfer.
- [ ] An object in use by an attempt survives cleanup; cleanup on the MacBook touches
      only the Worker's own cache root, never DerivedData, simulator devices or another
      product's storage.
- [ ] Transfer, refusal and count labels read correctly in the menu in English, Spanish,
      German, French and Japanese.

Matching real Studio and Worker content hashes is owed to the real-unit checklist below
and to S-13.

## Real-unit checklist (F-04, constructed by S-07)

Run against the installed signed Worker on the enrolled MacBook, paired with the real
Studio controller, on a package the Studio built. Record the date, host, Worker commit,
the declared Target/Class and the evidence path beside each item when it is observed.
Construction used recorded invocations only: the Worker has started no Xcode test, and
none of these has been observed. Landing S-07 grants none of them.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core attempt, result and artifact contracts | `signalbox-core` `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` |
| Execution adapter | `claude-config` `8980eb8986f345fbf4f10a272e82b7bc41b8f12e`, `scripts/worker-unit-executor.py`, SHA-256 `9b10a65a0814205ddbde6462ca78970e4a9687c859788e5782f0291945485910` (contract `verifier-unit-executor-v3` over `UnitExecutor`, result `verifier-unit-execution-v1`). Not linked into the Worker: started as a child process pinned by that digest (D-05). |
| Adapter binding | Constructed, never run against the real adapter. `UnitExecutorChild` conforms to the execution seam and is tested with the adapter's own recorded dialogues and a stand-in child. Nothing in the service constructs it. |
| Adapter on the host | Not created. The pinned script is not in the active tooling checkout on any host, and no host has run its `prepare` step, so on a real Mac today the adapter is unavailable. |
| Order contract | S-35 still needs to wire the authenticated order. The paired route refuses `executePartition`. |
| Relocation evidence | A local fixture proves relocation at the pinned adapter revision. The real paired order still needs the exact admitted evidence. |
| Adapter descriptors and enrolment | Not created on any Mac. S-44's setup writes the adapter's private execution and admission descriptors with the enrolment; running it on the MacBook is S-46. |
| Production execution roots | Not created. Needs Worker-owned arena and evidence roots beneath configured BuildDrive storage on the MacBook. |

Pending:

- [ ] One Studio-built unit partition runs on the MacBook without compiling, resolving
      packages or signing there; the manifest and provenance hashes on the Worker equal
      the Studio's own.
- [ ] The tests the Worker reports are exactly the tests in the raw result bundle, with
      the same counts; the raw bundle and log are where the report says.
- [ ] One deliberately failing unit test is reported as failed, with its identifier, and
      its raw result is kept.
- [ ] A partition in which no test runs, or whose bundle is missing, is reported as unable
      to verify, never as passed.
- [ ] The invocation the adapter recorded names only the admitted package, the reserved
      simulator and this attempt's own arena and result directory.
- [ ] After the run only the reserved simulator was shut down, the reservation is
      released, and no other simulator, DerivedData or cache on the MacBook was touched.
- [ ] A run whose test process does not exit leaves the reservation held, the evidence in
      place and the Worker refusing its next order.
- [ ] A simulator UI, pointer UI or physical-device order is refused on the real Worker
      and starts nothing.
- [ ] Running, result and refusal labels read correctly in the menu in English, Spanish,
      German, French and Japanese.

A real unit run proves one partition on one Worker. The complete local and remote gate,
with the Studio's own proof, is a separate record: its receipt half is the checklist
below, and the rest is owed to S-13.

## Receipt checklist (F-04, constructed by S-08)

Run against the installed signed Worker on the enrolled MacBook, paired with the real
Studio controller, after a real unit partition has run there. Record the date, host,
Worker commit, the receipt reference and the evidence path beside each item when it is
observed. Construction used recorded invocations and a stand-in for the Studio: no
receipt has been sent to a real Studio, and none of these has been observed. Landing
S-08 grants none of them.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core result and completeness contracts | `signalbox-core` `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (`ResultReceipt`, `ResultCompletenessPolicy`) |
| Receipt contract | Not created. Core has no operation or stream that carries a receipt and its evidence; the Worker's `ReceiptTransport` is its own provisional seam. |
| Studio receipt endpoint | Not created. Control has no endpoint that takes a receipt, validates the raw result and answers with the gate's standing. |
| Transport binding | Not created. Nothing joins the seam to the paired controller connection, and nothing in the service constructs a collector or an uploader. |
| Real unit run | Not observed. Everything in the real-unit checklist above comes first. |

Pending:

- [ ] After a real Studio-built unit partition, the Studio holds a receipt naming that
      attempt, with the same manifest and provenance hashes it sent, and its own
      validation of the raw result agrees with the tests the receipt lists.
- [ ] Every file of the real `test.xcresult` reaches the Studio with the size and hash
      the receipt gives, within the collection bounds; the bounds are adequate for a
      real bundle or are revised with evidence.
- [ ] A real log longer than its bound arrives cut, says so, and the whole log is still
      on the MacBook.
- [ ] A deliberately failing partition's receipt is held by the Studio as a failure, and
      a later attempt does not replace it.
- [ ] An upload interrupted by closing the lid or dropping the link leaves the evidence
      on the MacBook and completes on the next try without sending what the Studio holds.
- [ ] The complete local and remote gate passes with the Studio's own proof, and the
      Worker shows the gate, landing and acceptance only as the Studio reports them.
- [ ] Receipt, upload and standing labels and counts read correctly in the menu in
      English, Spanish, German, French and Japanese.

## Named-pairing checklist (F-02, constructed by S-15)

Run on the MacBook with the signed Worker installed, against the real Studio once its
listener exists. Record the date, host, Worker commit and the evidence path beside each
item when it is observed.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core identity and frame contracts | `signalbox-core` `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` |
| Studio listener | Not created. `signalbox-control:S-20` builds it against the endpoint contract in [installation](INSTALLATION.md). |
| Link identity on this Mac | Not created on any real Mac. S-14 landed the action **Create this Mac's identity**; until a person chooses it the menu reads **Worker identity required**. See the next checklist. |

Pending:

- [ ] The Studio's pending row for this Mac shows the same eight characters the
      Worker's menu opens on as **This Mac's name**.
- [ ] After the Worker's service is restarted, and after the Mac is restarted, the
      name is unchanged and the Studio still accepts the approved Worker.
- [ ] The Studio accepts this Mac's readiness report on the paired link, which it
      does only when the report's machine is the introduced one.
- [ ] The first request to a local address shows macOS's local-network dialog with
      this product's own reason; record its exact wording and whether it names the
      app or the service. A person allows it; nothing automates the answer.
- [ ] With local-network access refused, the menu reports a failure and no pairing
      is proposed.

## Link-identity checklist (F-02, constructed by S-14)

Run on the MacBook with the signed Worker installed and its service enabled. A person
does every step at that Mac; nothing here is answered or clicked by an agent. Record the
date, host, Worker commit and the evidence path beside each item when it is observed.

Constructed and tested without a real host: the action through an in-memory keychain,
and the real Keychain calls in a throwaway keychain file. Nothing below has been observed.

Pending:

- [ ] Before the action the pairing menu reads **Worker identity required** and offers
      **Create this Mac's identity**, with no address field.
- [ ] A person chooses **Create this Mac's identity** once. The menu shows **This Mac's
      key fingerprint** with 64 characters under it and the status becomes **Unpaired**.
      Record the fingerprint. Record whether macOS showed any password or Keychain
      prompt, and its exact wording if it did.
- [ ] Keychain Access shows one certificate and one private key named
      `com.signalbox.worker.tls.identity` in the login keychain, and exporting the key
      is refused.
- [ ] After the Worker's service is restarted, and after the Mac is restarted, the menu
      shows the same fingerprint without the action being chosen again.
- [ ] **Request pairing** then dials the Studio with no Keychain prompt, and the key
      the Studio pins for this Mac has the fingerprint the menu shows.

## Recovery checklist (F-05, constructed by S-09)

Run on the paired hosts during S-13, with the logs of each step preserved. Record the
date, hosts, Worker, Core and Control commits, the lease script's digest and the evidence
path beside each item when it is observed.

Constructed and tested without a real host: recorded invocations in the execution
adapter's place, stand-in service lifetimes over one journal directory, a stand-in lease
backend and Studio, and harmless local processes for the stop itself. Nothing in the
service constructs a supervisor, and nothing below has been observed. See
[recovery](RECOVERY.md).

Not yet possible on any host, and why:

| Item | What is missing |
|---|---|
| Releasing a reservation after a service restart | S-31 covers recorded backend replies. Service startup and the real process handoff are pending. |
| Stopping a real test process after a restart | S-32 proves the recorded handoff and group checks. A real paired interruption and recovery remain pending. |
| Expiry, replacement and a restarted Studio from a real controller | No controller route renews, invalidates or presents itself to the Worker. |

Pending:

- [ ] With a real unit partition running, the Studio is disconnected for longer than
      ninety seconds. The Worker stops that attempt's test process group and nothing
      else, the menu reads **Attempt fenced: Authorization expired**, the simulator is
      shut down and its place released, and the evidence directory holds what the run
      left plus the stop's log.
- [ ] The Worker's Mac sleeps for longer than ninety seconds mid-run. On wake the
      attempt is fenced at once, however short the time awake.
- [ ] The Studio gives a running partition to a new attempt. A pass the old attempt
      then reports is shown as unable to verify, its receipt reads **Receipt withheld —
      attempt no longer current**, and the Studio's gate does not count it.
- [ ] The Studio is restarted mid-run. The attempt is fenced as **Studio restarted**,
      and a receipt completed before the restart is still accepted.
- [ ] The same finished result sent twice, and the same order sent twice, change nothing.
- [ ] The Worker's service is stopped mid-run and started again. The menu shows the
      attempt fenced as **Worker service restarted**, the recorded test process is
      stopped, no other process on the Mac is, and no new order is taken until the
      reservation is settled.
- [ ] A receipt for a genuine test failure whose upload was interrupted by a service
      restart reaches the Studio afterwards unchanged, and the Studio does not order the
      partition again as infrastructure recovery.
- [ ] A test process that cannot be confirmed gone leaves the simulator place
      unavailable, and the menu reads **Capacity quarantined — cleanup not confirmed**.
- [ ] After a run that left a process behind, a different process is given the same
      number (or the Mac is restarted). Nothing is signalled, and the menu reads
      **Process number reused — nothing stopped** or shows the process as stopped after
      a restart of the Mac.
- [ ] A journal made unreadable by hand makes the Worker refuse new work and say
      **Recovery record unreadable — new work refused**; it is not rewritten.

## Pause, drain and stop checklist (F-05, constructed by S-10)

Run on the paired hosts during S-13, with the logs of each step preserved. Record the
date, hosts, Worker, Core and Control commits, the lease script's digest and the evidence
path beside each item when it is observed.

Constructed and tested without a real host: recorded invocations in the execution
adapter's place, stand-in service lifetimes over one journal directory, a stand-in lease
backend and Studio, and a count where the service would exit. Nothing in the service
constructs the owner of these controls and the menu does not offer them, so nothing
below can be observed yet. See [pause, drain and stop](DRAIN.md).

Not yet possible on any host, and why:

| Item | What is missing |
|---|---|
| Any of the controls on an installed service | The service does not construct the drain owner, and the menu has no route to one. |
| A stop that completes after an attempt was left unconfirmed | The installed service still needs the recovery and drain owners connected. |

Pending:

- [ ] With a real unit partition running, **Pause new work** is chosen. The Studio's
      next request to this Worker is refused as **Paused**, the running partition
      finishes with its real result, its receipt reaches the Studio, and the menu reads
      **New work paused** throughout. The readiness report the Studio receives names
      **Paused** as the reason.
- [ ] A request that was already waiting for the simulator when the pause was chosen is
      admitted after **Resume**, ahead of a request made later, and only once the Mac is
      ready and the simulator is free.
- [ ] **Stop service after current work** is chosen mid-run. The partition finishes, its
      evidence and receipt reach the Studio, and only then does the service stop;
      `launchctl print` shows it gone, and no simulator reservation of the Worker's is
      left on record in the lease backend.
- [ ] The same, with a deliberately failing partition: the Studio holds the failure
      before the service stops.
- [ ] The service is started again after such a stop, by a login or by opening the menu.
      It takes no work, the menu reads **Stopping after current work**, and it stops
      again. After **Resume** it takes work.
- [ ] **Stop current work** is chosen mid-run. That attempt's test process group and its
      one simulator stop and nothing else on the Mac does, the menu reads **Attempt
      fenced: Stopped on this Mac**, the evidence directory holds what the run left plus
      the stop's log, the Studio never counts the attempt as passed, and the Worker goes
      on taking work.
- [ ] Closing the menu app during each of the above changes nothing: the service keeps
      running, and reopening the menu shows the same state.
- [ ] The Mac is restarted while paused. After login the menu still reads **New work
      paused**.

## Short-display menu (S-53)
S-53 holds the menu and Settings to the display's height and scrolls what does not fit, keeping the menu's footer
in view. Its proof is app-hosted tests and headless captures at a 480-point budget
([review](REVIEW.md#every-menu-action-stays-reachable-s-53)); none of the following has been observed. Issue B-31
stays open until they are.
- [ ] On a real short display (a 768-point-high screen, or a scaled resolution that leaves less than the tallest
      menu), the open menu ends inside the screen with Settings… and Quit menu visible, and scrolls to its last
      action, for an idle, a testing, a stop-confirmation and a blocked menu.
- [ ] The same display: Settings opens inside the screen and scrolls to Stop idle service.
- [ ] Real key traversal: with Full Keyboard Access on, Tab moves through the menu in its drawn order into the
      scrolled part, which scrolls to show the focused control, and Cancel in the stop confirmation returns focus to
      Stop….
- [ ] VoiceOver reads the scrolled menu in order, reaches its last action and the footer, and says nothing extra
      for the scroll area.
- [ ] Long German and Japanese labels on that display: nothing is cut short.
- [ ] Greg's visual approval of the short-display pictures, in his own words in docs/REVIEW.md.
## Connected Mac awaiting work (S-54)
S-54 reads a linked, idle Mac whose only readiness reason is `requirementsUnknown` as **Connected — awaiting
work**, with one neutral line, **No new work until the Studio sends job requirements**. Its readiness report stays
blocked and ineligible. Two new fixtures show it: `service-connected-awaiting`, and
`service-connected-awaiting-blocked`, the same Mac on battery with battery work not allowed, which keeps its warning.
Recorded on 2026-12-20 from source `81e77b1` (Debug, fresh arena `/Users/greg/DerivedData/adhoc/worker-s54.Le9REv`):
- App-hosted `SignalboxWorkerTests/MenuStatusTests` and `SignalboxWorkerTests/InterfaceStateTests`: 78 tests passed.
- The complete review set exported without filters with `--built` from that build: `/Volumes/NVMe-A/Build.noindex/evidence/worker-s54-192`, 89 states, both
  appearances and all five languages. Against the S-53 final export (87 states) the 87 shared records differ only in
  per-run values (ages, fixture key fingerprints, pairing tokens, receipt digests, arena paths); 54 images differ,
  all in the nine states that draw a fingerprint or token. The comparison and its index, with the new fixtures beside
  `service-connected` and `service-connected-blocked` from the S-47 baseline (`63d0336`) and S-53, are in
  `~/BuildDrive/evidence/signalbox-worker-s54-kiro/INDEX.md`.
- Spoken labels: the hosted accessibility test reads the status, the place and the admission line in order in
  en/de/fr/es/ja, with no setup words, and the menu bar label "Signalbox Worker — Unavailable · Connected — awaiting
  work" and its translations.
Still to be made, none of which has happened:
- [ ] VoiceOver on the running menu of a Mac waiting for requirements: the status, the admission line and the menu
      bar label in each language.
- [ ] A real paired Mac shown waiting before the Studio sends job requirements.
- [ ] Greg's visual approval of the two new pictures, in his own words in docs/REVIEW.md.
## Other sections

Lifecycle, the rest of pairing, readiness, simulator UI and visual
first-look acceptance remain pending in their owning slices and are not yet listed here.
