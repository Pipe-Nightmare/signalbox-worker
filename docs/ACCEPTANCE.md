# Signalbox Worker acceptance

No acceptance has happened. Nothing below has been observed on a real host.

This file holds the checks that only a real Mac, a real paired Studio or Greg can
settle, with the dependency identities they must be run against. Construction evidence
(fixtures, replayed transcripts, app-hosted tests, headless captures) never ticks a box
here. W0 integrates the remaining sections at rollout (S-13).

## Admission checklist (F-03, constructed by S-05)

Run against the installed signed Worker on the enrolled MacBook, paired with the real
Studio controller. Record the date, host, Worker commit and the evidence path beside
each item when it is observed.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core admission contract | `signalbox-core` `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (protocol 1.2) |
| Lease script | `claude-config` `9ce89dc892f865b2c068b54a815b33e01c944a1f`, `scripts/simulator-lease.py` SHA-256 `94532e4f67565fb6210b1248b28c421ec40f3f1e531a6abdff20c9a3a5e166d2` |
| Host enrolment | Not created. Needs the per-user enrolment file and an explicit one-simulator policy on the MacBook. |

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

## Artifact checklist (F-04, constructed by S-06)

Run against the installed signed Worker on the enrolled MacBook, receiving a package the
real Studio controller built and prepared. Record the date, host, Worker commit and the
evidence path beside each item when it is observed. Construction used synthetic local
packages only; none of these has been observed.

Dependency identities for this checklist:

| Dependency | Identity |
|---|---|
| Core artifact contract | `signalbox-core` `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (manifest, path rules and eligibility policy) |
| Control sender | `signalbox-control` `08fd2dfb528e53a508776e0b12f3b393acfdebe6` (`ArtifactSender`, package of `manifest.json`, `seal.json`, `payload/`) |
| Prepared-product producer | `claude-config` `139fd6bc45b5f636f18ee4742d6ce024a5e32b89`, `scripts/PreparedArtifacts`. Its packages currently declare execution relocation unverified. |
| Artifact offer and chunk contract | Not created. Core has no control operation carrying a trusted artifact offer and no frame contract for artifact chunks, so the Worker's receiver is not wired to a controller. |
| Production cache root | Not created. Needs a Worker-owned root beneath configured BuildDrive storage on the MacBook. |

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

Matching real Studio and Worker content hashes is owed to S-07 and S-13.

## Other sections

Lifecycle, pairing, readiness, execution, recovery, simulator UI and visual first-look
acceptance remain pending in their owning slices and are not yet listed here.
