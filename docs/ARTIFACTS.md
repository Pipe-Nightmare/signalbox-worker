# Worker artifact admission

The Worker keeps a transferred test package only when every byte, path and toolchain
value matches what the Studio declared, and nothing else can be found in its cache.

Construction only. Nothing is run from the cache, no chunk has crossed a network, and no
real Studio package has been received. See [acceptance](ACCEPTANCE.md) for what is still
owed.

## What decides

Eligibility belongs to Core's artifact contract, pinned at Core
`d56f1ca8e8930656581c3bac222c9e1b3608d4fd`: the manifest, its digest, the path rules and
`ArtifactEligibilityPolicy`. The Worker reimplements none of them. It adds the parts
Core cannot do without a disk: receiving bytes, building the declared tree, re-reading
that tree, and publishing it.

The package shape is the one Control's landed sender produces (signalbox-control
`08fd2df`): `manifest.json`, `seal.json` and regular files under `payload/`, announced in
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
- **Bounded.** 64 MiB and 4096 entries per package, 4 MiB per metadata file, chunks no
  larger than the bulk frame. One transfer per receiver; a second is refused without
  disturbing the first.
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

Nothing in the service calls the receiver yet. Core has no control operation that
carries a trusted artifact offer and no frame contract for artifact chunks (its
architecture leaves chunks to a "service-owned stream"), so there is nothing committed
to wire the receiver to. [Unit execution](EXECUTION.md) was built against the same gap
and reads objects from this cache through the same seams; the contract and the production
cache root beneath configured BuildDrive storage are still owed.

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
