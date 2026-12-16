# Worker artifact admission

The Worker keeps a transferred test package only when every byte, path and toolchain
value matches what the Studio declared, and nothing else can be found in its cache.

Construction only. Nothing is run from the cache, no chunk has crossed a network, and no
real Studio package has been received. See [acceptance](ACCEPTANCE.md) for what is still
owed.

## What decides

Eligibility belongs to Core's artifact contract, pinned at Core
`21a52e517d7784c2c94d99c7d5a19e3242cf0b11`: the manifest, its digest, the path rules and
`ArtifactEligibilityPolicy`. The Worker reimplements none of them. It adds the parts
Core cannot do without a disk: receiving bytes, building the declared tree, re-reading
that tree, and publishing it.

The package shape is the one Control's landed sender produces (signalbox-control
`1ef1655`): `manifest.json`, `seal.json` and regular files under `payload/`, announced in
that order with a size and SHA-256 each. Directories, symbolic links and modes travel
only as manifest entries.

## Pieces

| File | Role |
|---|---|
| `Services/WorkerService/ArtifactReceiver.swift` | One transfer at a time: header checks, ordered chunks, validation and the status the menu shows. |
| `Services/WorkerService/ArtifactCache.swift` | The owned cache root, staging, exclusive publication, references and cleanup. |
| `Services/WorkerService/ArtifactFixture.swift` | App-only synthetic package and replays through the real receiver. Not compiled into the helper. |
| `Apps/Worker/ArtifactView.swift` | Native view and headless capture of a transfer and the cache. |

## Stages

1. **Offer.** A trusted `ArtifactOffer` names the manifest digest, provenance digest,
   candidate tree, plan, configuration, partition, environment and the Studio's remote
   evidence. The receiver never takes these from the sender's header.
2. **Receive.** The header must agree with the offer and add up. Each chunk is for the
   next announced file at the next offset. Bytes are spooled under private numbered
   names in the transfer's own staging directory, so no name a sender chose is ever used
   as a place on disk. Each file's digest is checked as it completes.
3. **Validate.** Core's policy is run twice: once on the declaration before any declared
   path exists, then on the tree actually built, re-read from disk without following
   links. The Worker is always a remote location, so the Studio's relocation evidence for
   this exact manifest is required.
4. **Publish.** One exclusive rename moves the finished tree to
   `objects/<manifest sha256>`. Until that rename there is no object to find, reference
   or run.

Transfer, admission and (later) collection are separate stages with separate status.

## Rules the Worker enforces

- **Exact content.** A changed, missing, extra or truncated file is refused, as is a
  file whose bytes match the header but not the manifest.
- **Exact toolchain.** Architecture, Xcode version and build, simulator runtime build,
  device model, verifier and protocol must match the Worker's observed capabilities, and
  the work kind must be allowed with simulator capacity. Unobserved capabilities refuse.
- **Nothing escapes.** Traversal, absolute paths, links that resolve outside the
  package, link cycles, entries beneath a link and required paths that are not declared
  are refused before anything is built. Every entry's parent must be a declared
  directory.
- **Declared metadata survives.** File and directory modes, symbolic links (target
  verbatim, never followed) and signature resources are stored as declared. The seal's
  signature declarations must name declared members.
- **No credentials.** Signing keys, provisioning profiles, environment files, source
  control and build-cache directories are refused by name, and private-key armour is
  refused by content.
- **Bounded.** 256 MiB (268,435,456 bytes) and 4096 entries per package, 4 MiB per
  metadata file, chunks no larger than the bulk frame. The 256 MiB product bound is one
  bound shared by Control's sender and the Worker's cache, sized to hold a real app-hosted
  unit product (Moon Cola's `Testing` product is 107,139,188 bytes) with 2.5x headroom.
  The package header (one path, size and SHA-256 per member) has the 4 MiB metadata
  bound too, not the control frame's (B-19, with signalbox-control B-24): Moon Cola's,
  695 members, is about 167 KB. A longer one is refused as `tooLarge` at `header`.
  One transfer per receiver; a second is refused without disturbing the first.
- **Interruption leaves nothing.** A dropped link, a refused transfer or a receiver that
  goes away removes its staging. Staging left by a dead process is never an object and
  is removed by the next cleanup.
- **Owned cache only.** The root must be a canonical, private directory the user owns,
  carrying this Worker's marker. Another product's directory is never adopted. A root
  has one owner at a time, held by a lock on the marker, so a second service cannot
  clean up what the first is using. Cleanup
  removes only marked objects with no reference, oldest first, by age or size; anything
  else under the root is counted and left alone.
- **References.** A referenced object cannot be evicted or cleaned. A cached object is
  re-validated from disk each time it is offered; a damaged one is replaced when
  unreferenced and refused when in use.

## Production state

The service opens the cache once at the private S-29 location. It accepts a
1.3 controller presentation on the authenticated control connection, then a 1.4
product offer for this installation and presentation. Core checks the actual
paired peer and the approved key. A new connection needs a new presentation.
Unknown host capabilities or a missing cache cannot produce an acknowledgement.

One offer owns the paired bulk stream at a time. Each length is four-byte
big-endian, checked before reading 1–65,536 bytes (one chunk). Concatenated records contain
a length-prefixed JSON member header (1 byte to the 4 MiB metadata bound) followed by the member bytes in order.
The offer's package hash covers that inner length, the header including seal
digest, and the files. The offer supplies the manifest and relocation proof.
The receiver stages every stream, even on replay, and checks the full hash,
inventory and any existing cache entry before replying `received` on control.
A failed transfer closes both streams. Heartbeats continue during bulk reads.

See the [Control wire format](https://github.com/Pipe-Nightmare/signalbox-control/blob/1ef165511a68fc65a9e1c6e629afc77c773e57c2/docs/INTEGRATION.md#paired-package-wire-format).
Cache admission takes no execution claim. S-35 owns ordering a partition.

Other limits, all intended for now:

- Real verifier packages currently declare execution relocation as unverified, so a real
  package would be refused as not proven remote-eligible.
- Native code signatures are not evaluated here; the bytes and the producer's
  declarations are preserved for the execution adapter.
- References are held in memory and do not survive a service restart; recovery owns
  reconciling them.
- The live service menu does not show transfers: `ArtifactView` renders fixture replays
  only.

## Native output

After the canonical gate, with new absolute PNG/JSON paths and an existing private
scratch directory:

```sh
SIGNALBOX_WORKER_ARENA="<gate arena>" ./tools/run-worker.sh --built --artifact-fixture admitted --artifact-scratch "$HOME/BuildDrive/scratch" --capture "$HOME/BuildDrive/evidence/new-artifact.png" --state "$HOME/BuildDrive/evidence/new-artifact.json"
```

Fixture names are `admitted`, `receiving`, `corrupt`, `escape` and `toolchain`; both
appearances and `en|es|de|fr|ja` are supported. Each run builds a throwaway cache under
the scratch directory, sends a synthetic package through the real receiver and removes
the cache afterwards. The JSON records the status, the announced files, the cache
snapshot, the published object's tree and `executionEnabled: false`. The package is
synthetic and its relocation evidence is a fixture claim, not a Studio result.
