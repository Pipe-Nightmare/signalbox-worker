# Developer per-user installation

The menu and its signed background service are separate processes. Quitting the menu closes its local connection; the service retains its session. A second menu connects to that same service. No pairing or execution is enabled by installation.

## Identity and build

The established local development team is `9372WR2F3F`. The app identifier is `com.signalbox.worker`; its bundled command-line helper is `com.signalbox.worker.service`. Both use Apple Development signing and hardened runtime. Core remains pinned to `4b9d449e6f9de4c06caa5d7ac65bbccff2aa322d`. This is developer installation, without notarization, release or upload.

From an owned worktree, build and test with:

```sh
./test/run.sh --arena "$HOME/DerivedData/adhoc/signalbox-worker-s02"
```

The app embeds `Contents/Library/HelperTools/SignalboxWorkerService` and `Contents/Library/LaunchAgents/com.signalbox.worker.service.plist`. The LaunchAgent uses a bundle-relative executable, one per-user Mach service and an Aqua login session. Its `ProcessType` is `Standard`: the service starts the unit's `xcodebuild`, which inherits it, and as `Background` the simulator setup ran about four times slower and on 2026-12-17 outlived Xcode's simulator instruments hub (B-30). It has no root privileges, pre-login execution or user-independent daemon. No plist is manually installed into a LaunchAgents directory.

## Install and inspect

Choose an unused destination in the current user's Applications directory. Preserve an existing installation before replacing it; stop its idle service first. The example refuses to overwrite:

```sh
candidate="$HOME/DerivedData/adhoc/signalbox-worker-s02/Build/Products/Debug/Signalbox Worker.app"
installed="$HOME/Applications/Signalbox Worker Development.app"
test ! -e "$installed" && ditto "$candidate" "$installed"
codesign --verify --strict --deep "$installed"
app="$installed/Contents/MacOS/Signalbox Worker"
LLVM_PROFILE_FILE=/dev/null "$app" --service status
LLVM_PROFILE_FILE=/dev/null "$app" --service install
```

Registration uses `SMAppService.agent(plistName:)` from the signed app. If macOS requires approval, the command returns exit 2 with a concrete setup state. The user must approve this exact developer app in System Settings → General → Login Items & Extensions before retrying `--service probe`. Do not bypass or automate protected approval. A never-registered service may report either missing or configuration unavailable; the menu shows a missing service as setup step 1, Install the service, with its button, and configuration unavailable as a service problem with Install service, so both offer the install. Registration errors remain explicit.

Launch the installed app normally to show its service menu. Its Refresh service action and five-second refresh while the menu is open read actual registration and connection status. Connected means local service contact only: Unpaired and Execution disabled remain visible. Fixture arguments and captures use the permanent fixture composition and never register or contact a live service.

## Reconnect evidence

Each probe runs the actual signed app as a new client process, connects through authenticated XPC, records the helper PID and random service session ID, then closes only that client:

```sh
LLVM_PROFILE_FILE=/dev/null "$app" --service probe
LLVM_PROFILE_FILE=/dev/null "$app" --service probe
```

Both records must show the same session and helper PID. The native menu's Quit action likewise terminates only the menu process. Reopening or opening a second client reuses the supervisor. The local transport requires the exact helper signature; the listener requires the exact client signature, the established team and the current execution user. There is no unauthenticated snapshot or shell/execution endpoint.

For headless native inspection of the actual service menu:

```sh
LLVM_PROFILE_FILE=/dev/null "$app" --service capture en light > "$HOME/BuildDrive/evidence/worker-service-new.png"
```

Choose a new output path and inspect it. The capture reads the real registration and service snapshot, renders the same SwiftUI menu, then disconnects. Supported languages are en/es/de/fr/ja; appearances are light/dark. Capture exit 0 proves rendering, not service permission or readiness: retain a separate probe record. `--service status` exit 0 likewise means a status record was produced, including unavailable/setup states. Probe/install require an authenticated session for exit 0.

## Stop, logout and remaining acceptance

`--service stop` and Stop idle service ask the supervisor to atomically refuse new work and acknowledge an idle stop. Only after that acknowledgement does the app unregister this per-user service through SMAppService. The helper's own exit affects no other process. Active work refuses this operation. If the connection or unregister fails, the app reports failure and never claims the service stopped.

Pausing new work, stopping the service after its current work and stopping current work are three separate controls, described in [pause, drain and stop](DRAIN.md). They are constructed and tested against stand-in service lifetimes only: nothing in the service constructs their owner, this menu does not offer them and `--service` has no command for them, so on an installed service **Stop idle service** is still the only stop, and it still refuses while work is held. When they are wired, stopping after current work will end in the same atomic stop, taken by the service itself once nothing of its own is left running, reserved, waiting or uncollected; it will not unregister the service, so a login or a client that starts it again finds the stop still recorded until somebody resumes. Closing the menu app is none of these and never stops the service.

```sh
LLVM_PROFILE_FILE=/dev/null "$app" --service stop
launchctl print "gui/$(id -u)/com.signalbox.worker.service"
```

After successful idle stop the second command should report no such service; verify the previously recorded helper PID is gone. No PID search, pattern kill or global launchd changes are required. Explicit Install the service (setup step 1 in the menu) is needed to enable it again.

Logout and reboot end this per-login process; an approved registration permits a fresh service session on the next login. UI closure does not simulate either event. Revoking background permission must show Setup with step 1 current and its Open Login Items button, and prevent contact, without fabricating Ready. Actual permission revocation, logout/restart, signed MacBook installation, paired two-host operation and Greg's visual first look remain separate pending acceptance. This local construction does not claim any of them.

The source and test evidence is recorded in the S-02 receipt under the shared run directory. Do not delete or replace the retained developer app or build arena while another session is using it.

API authority: [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice), [peer signature enforcement](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement(_:)), and [listener signature enforcement](https://developer.apple.com/documentation/foundation/nsxpclistener/setconnectioncodesigningrequirement(_:)).

## S-03 pairing construction and setup

The service now owns pairing independently of the menu. The Worker opens outbound Network.framework TLS 1.3 connections; it exposes no network listener. The signed same-user XPC boundary from S-02 exposes only pairing snapshot, begin, explicit approval, revoke and the creation of this Mac's own identity, alongside its existing lifecycle calls. Pairing never enables execution. Real Studio/MacBook pairing remains **pending** until Control supplies the complementary endpoint and both hosts are explicitly enrolled. No real host was enrolled during fixture construction.

Each Mac makes its own **link identity** (a private key and a certificate naming it) before it can pair. With the per-user service enabled and no identity yet, the pairing menu reads **Worker identity required** and offers one button, **Create this Mac's identity**. Choosing it asks the service, not the menu app, to make the identity, so the key's access list names the process that later dials with it. The service makes a P-256 key in that user's login Keychain, marked not exportable, and stores beside it a certificate labelled exactly `com.signalbox.worker.tls.identity`, the label the dialer asks for and checks. The menu then shows **This Mac's key fingerprint**: the SHA-256, in hex, of the key's public half, which is the value the Studio pins. Nothing is imported, exported or copied from another Mac, there is no certificate authority, and the public test identity is never used on a real host.

Trust comes from the code two people compare and the key the Studio then pins, not from the certificate, so the certificate is signed only by its own key. Security.framework has no public call that makes a certificate, so the service encodes one fixed shape by hand (`Services/WorkerService/LinkIdentity.swift`): version 3, the key above, ECDSA with SHA-256, the label as both subject and issuer, marked as its own authority, with a random serial. It is valid from 2026-01-01 to 2049-12-31 whatever this Mac's clock said when it was made, so two Macs whose clocks disagree still accept each other. Before anything is stored the service checks that the new certificate names this key and is really signed by it, then applies the same check it applies to the Studio's.

Choosing the action again returns the same fingerprint and writes nothing, because a new key would break the pin the Studio holds. The product has no rotation, replacement or deletion. A locked Keychain reads **Keychain is locked**; a Keychain that refuses the write reads **Worker identity could not be created**; a certificate under that label whose private key is missing reads **Worker identity is incomplete**. None of these prompts and none falls back to another credential. A key left behind by a failed attempt is used again by the next one rather than doubled. To start again from an incomplete identity, a person removes the leftover `com.signalbox.worker.tls.identity` items in Keychain Access; a Mac that was already paired must then be paired again.

When dialling, the Worker requests only this exact certificate label, checks the returned label, then resolves the associated identity. A missing, locked or inaccessible identity reports **Worker identity required** without prompting or falling back to another credential. There is no credential discovery or automatic import. No real Mac has made its identity yet: whether macOS shows any prompt when a person chooses the action is pending in [acceptance](ACCEPTANCE.md).

The menu opens on **This Mac's name** (since S-18, at its top beside the menu's status; VoiceOver reads it with that label): the first eight characters, in lower case, of this installation's identifier. The Studio shows the same eight for this Mac, so a person can tell which pending request is theirs. It is a label for matching two screens, never a credential.

The first connection to an address on the local network makes macOS ask this Mac's user to allow **Signalbox Worker** to find devices on the local network. The app and its service both carry the reason shown in that dialog (`NSLocalNetworkUsageDescription`), and the app carries it in en/es/de/fr/ja. A person must allow it at this Mac; nothing here answers it. That dialog has not been observed on a real host, and neither has which of the two texts macOS shows for a service inside an app.

With the per-user service enabled, enter the Studio LAN hostname/address and port in the menu and choose **Request pairing**. Discovery/address entry conveys no trust. Compare the complete verification code displayed on **both Macs**, then choose **Codes match — approve controller** only when they match. The proposal expires after 120 seconds measured by the Worker's monotonic clock, stays in memory only, and cannot survive service restart. A matching display alone does not approve. The service pins exactly one controller machine/installation plus instance identity and SHA-256 public-key fingerprint. An existing controller must be explicitly unpaired before another may be proposed. Changed controller identity/key is refused on reconnect; a new approval is required. Unpair closes the current channels before persisting revocation. Secure-storage failure is an error, never successful durable revocation; repair local storage before relying on restart persistence.

The approved Core pin/revocation lives in one per-user login Keychain item: service `com.signalbox.worker.pairing`, account `controller-v1`, protected by the user’s Keychain access controls. Only the nonsecret network address lives in service preferences. Private keys are handed to Security/Network as a `SecIdentity`, never exported, serialized, printed or included in diagnostics. Fixed status/error vocabulary carries no peer-supplied text or raw frame bytes. Pending approval includes a public fingerprint and code for the user; neither is a private credential.

### Endpoint contract for the future Control pairing endpoint

This documents the Worker implementation. `signalbox-control:S-20` built its listener against this section, and the pairing exchange below changed in both repositories together under D-10 (B-05 here, `signalbox-control` B-11). Every message on every lane is a 4-byte big-endian byte count followed by that many bytes of JSON. The Worker's introduction, Control's reply and each later pairing message are at most 4096 bytes; control payloads use Core's 65,536-byte maximum and are rejected from their header before payload allocation.

1. TLS requires a local client identity. The peer leaf certificate must be signed by its own P-256 key with ECDSA and SHA-256, which the Worker checks directly over the certificate's signed part, because a trust evaluation does not check the signature of the anchor it is given. Its validity is then evaluated with Basic X.509 and that leaf as the explicit anchor; no ambient system CA, network fetch or hostname can silently grant work trust. Enrollment permits a cryptographically valid unknown public key only on its transient proposal stream. Approved reconnect additionally requires the exact pinned public key. The SHA-256 fingerprint is over `SecKeyCopyExternalRepresentation` of the certificate's public key (P-256 uses its external ANSI X9.63 point encoding), not over the certificate DER or an SPKI wrapper. Certificate renewal with the same key retains the pin, subject to certificate validity.
2. The Worker speaks first on each lane and says who is calling. On `control` and `bulk`:

   ```json
   {"lane":"control","nonce":"<base64 of 32 random bytes>","version":1,"worker":{"instanceID":"<UUID>","machine":{"installationID":"<UUID>"}}}
   ```

   On `enrollment` it sends a commitment to its nonce in place of the nonce, and no `nonce` key:

   ```json
   {"commitment":"<base64 of SHA-256 of the 32 nonce bytes>","lane":"enrollment","version":1,"worker":{"instanceID":"<UUID>","machine":{"installationID":"<UUID>"}}}
   ```

   - `version` is 1. No listener for this contract existed before the `worker` key was added, so there is no older Worker to stay compatible with: refuse an introduction without it.
   - `lane` is `enrollment`, `control` or `bulk`. Each nonce is 32 fresh random bytes, new for every introduction. An `enrollment` introduction carrying `nonce`, or a working lane's carrying `commitment`, is malformed: a Worker or Control from before D-10 therefore fails the other's first or second message, and a mixed pair never shows a code.
   - `worker.machine` is Core's `MachineIdentity`. It is the same machine every readiness report from this Mac names as its source; the Worker reads both through one function, so they cannot differ. Control refuses a report whose source machine is not the introduced one.
   - `worker.instanceID` is a second identifier this Mac creates once and keeps across restarts. Both identifiers are UUIDs in Foundation's upper-case text form and live in the service's preferences as `com.signalbox.worker.installation-id` and `com.signalbox.worker.instance-id`. Removing either makes this Mac a different Worker, which must be paired again.
   - The Worker writes the keys in sorted order and ordinary JSON string escaping applies (a `/` inside the base64 arrives as `\/`). Read it with a JSON parser, never by position.
   - It carries no hostname and no display name. Control names a Worker by the first eight characters of the installation identifier in lower case, and the Worker's menu shows the same eight.

   On `control` and `bulk`, Control replies with `ControllerHello`, exactly `{version: 1, controller, workerNonce, controllerNonce}` in Foundation's default JSON coding: its Core `ControllerIdentity` (`{machine: {installationID}, instanceID, epoch}`), the Worker's nonce echoed, and 32 fresh random bytes of its own (Data values are base64). No code is derived on these lanes.

   On `enrollment` the exchange is four messages, so that each side commits to its nonce before either nonce is revealed (D-10, D-11):

   1. The Worker's introduction above, with `commitment` = SHA-256 of its nonce `wN`.
   2. Control replies with `ControllerCommitment`, exactly `{version: 1, controller, workerCommitment, controllerCommitment}`: its `ControllerIdentity`, the Worker's commitment echoed, and SHA-256 of 32 fresh random bytes `cN` of its own. Control has not seen `wN` yet.
   3. The Worker sends `{"workerNonce":"<base64 of wN>"}`, only after it has read and checked message 2. Control refuses a nonce that is not 32 bytes or whose SHA-256 is not the commitment it was introduced with, logs `link.malformed`, records nothing and closes without revealing `cN`.
   4. Control sends `{"controllerNonce":"<base64 of cN>"}` once its endpoint has recorded the request, then closes. The Worker refuses a nonce that is not 32 bytes or whose SHA-256 is not `controllerCommitment`.

   The Worker re-encodes every reply and refuses one with any other key or type. Unknown versions, a wrong echo and a nonce or commitment of the wrong length refuse the exchange. A refused request is closed before message 4, so the Worker shows no code. Both displays then derive the same verification code: the first four bytes of SHA-256 over `wN`, then `cN`, then the UTF-8 bytes of the Worker's lower-case hexadecimal public-key fingerprint, then the controller's, shown as eight upper-case hexadecimal characters. Each side takes both fingerprints from the TLS handshake it is in: its own key and the certificate the other side presented. A controller that answers second cannot search for a `cN` that makes the code it wants, because it committed to `cN` before seeing `wN`, and a relay that holds neither Mac's private key presents its own key to each side, so the two Macs show different codes. With `wN` and `cN` each 32 bytes of `01` and `02`, a Worker fingerprint of `ab` repeated and a controller fingerprint of `cd` repeated, the code is `3313A4FE`; both repositories' tests pin this value. This display is meaningful only within the active TLS exchange and explicit two-host approval procedure.
3. Enrollment closes immediately after producing its proposal; it never decodes work frames. After explicit Worker approval, reconnect opens independent **control** and **bulk** TLS streams, checks both certificate pins and both presented Core identities/epochs, and rejects mismatch. The service reconnects after interruption without changing its pin. Every control frame is authorized again against the current approval, including after an awaited read. Only heartbeat and snapshot request operations are accepted in S-03; execution, pause, drain and cancellation are refused until their own slices implement them. Unknown operations and extra Core frame keys fail decoding. No shell/command endpoint exists.
4. Bulk is a distinct connection with individual chunks bounded to 65,536 bytes. It never queues on the control stream. Transfer admission/content semantics remain S-06. Pairing does not create artifact or execution authority. Read/write/handshake errors close the relevant session; no bytes can bypass the pin check.

### Permanent pairing evidence

`tools/run-worker.sh --built --pairing-fixture approved|pending|unpaired|error|identity --language en|es|de|fr|ja --appearance light|dark --capture <new-absolute.png> --state <new-absolute.json>` exports actual native composition with a visible **Fixture — no real peer approval** label. The fixture approves an in-memory controller only and records successful approval/reconnect plus unpaired, pending, changed-key, revoked, malformed, oversized, unsupported-major and wrong-operation rejections. It never accesses the production pin or TLS identity. Its state file also holds the introduction this Mac would send on each lane (`hello`), who it names (`worker`), the source its readiness reports would carry (`readinessSource`) and the menu's name (`snapshot.workerName`), all read from one fixed identity held in memory, never from this Mac's preferences. `error` is the menu of a Mac with no link identity, offering the create action; `identity` runs that action once against a keychain held in memory and exports the menu after it, with the status before and after, the fingerprint, what a second action returned and the certificate under `identity`. Each export makes a fresh key in memory that is gone when the process exits; no fixed private key ships in the app, and the login Keychain is never read.

App-hosted tests additionally run actual Network.framework mutual TLS against an owned loopback-only test listener using the public test identity imported **into process memory only** (macOS 15+). That listener exists only in the test bundle; the shipping Worker has none. The create action's real Keychain calls run in one test against a keychain file that the test makes and deletes: it is never added to the user's keychain list and never uses the product's label, and that test also runs loopback mutual TLS with the identity it made. Native certificate checks, loopback TLS and isolated test-only Keychain persistence are construction evidence, separate from real Control/Worker approval, signed two-host transport, MacBook lifecycle and Greg's visual approval.

## Local execution enrolment (S-28)

Since S-44 the service writes this file itself: see [owner setup](#owner-setup-s-44). The manual steps
below remain the record format and the rollback it follows.

Only the pilot operator enrols a Mac, after explicit opt-in. Pairing and the
generated hello identifiers do not enrol it. Choose one execution account per
physical Mac. Its single simulator place includes local unmanaged use.

1. Stop new requests, let existing work finish and stop the idle service. Sign in
   locally as the execution user. Read the numeric UID with `id -u` and the exact
   `IOPlatformUUID` from `/usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice`. Keep both
   local. Never copy a record from the Studio or use a pairing ID.
2. In that user's private `~/Library/Application Support/Signalbox` directory,
   inspect any existing record before proceeding. With a private umask (`077`),
   create `worker-enrollment.json` as a regular file owned by this user, mode
   `0600`, no shared ACL or links in its path, at most 4096 bytes. Replace the
   example UUID and number with the exact local values. Use only these keys.

   ```json
   {"machine_id":"00000000-0000-0000-0000-000000000000","execution_uid":501,"context":"worker-one-simulator-v1"}
   ```

3. Restart the service. Check a fresh report against observed simulator use.
   Missing identity or unavailable observation blocks new work. Inspect the file,
   current user, probes and reviewed script pin locally before continuing.
   A current observation grants no reservation or permission to execute.
4. To remove enrolment, drain and stop the idle service first. Verify this exact
   file and move it to private storage outside the service directory. Restart and
   confirm a fresh report shows unknown occupancy and unavailable lease observation.
   Revoke pairing separately if retiring the Mac. Removing the file does not
   release an outstanding claim or revoke a controller.

The operator never stores a boot value. Readiness reads `kern.bootsessionuuid`
each sample. The admission backend independently checks `kern.boottime` text.

## Owner setup (S-44)

The installed service writes this Mac's owner records itself, when its owner asks through the signed
app. It replaces steps 1–3 above; the S-28 file format is unchanged, and an enrolment written by hand
under S-28 is kept byte for byte. Setup is local to this Mac: it reads the hardware UUID, the current
user, Core's installation identifier from the service's preferences and the running service's own
executable. Nothing comes from the Studio, a request, a fixture or another Mac. It never pairs, never
touches the pairing Keychain item or the link identity, and grants no unit permission (S-45).

```sh
app="$HOME/Applications/Signalbox Worker Development.app/Contents/MacOS/Signalbox Worker"
LLVM_PROFILE_FILE=/dev/null "$app" --service enrolment   # read only: enrolled, notEnrolled, renewalRequired or refused
LLVM_PROFILE_FILE=/dev/null "$app" --service enrol       # write what is missing; refuses a changed service
LLVM_PROFILE_FILE=/dev/null "$app" --service renew       # the owner's explicit trust of a replaced service
```

Each prints one JSON record whose `enrolment` member names the standing and either an `outcome`
(`enrolled`, `unchanged`, `renewed`) or a `refusal`; it never names a path, digest or identifier. Exit 0
means the service is enrolled afterwards. The service refuses `enrol` and `renew` (`busy`) while it holds
work or is stopping: pause and let current work finish first.

It writes three private files (mode `0600`, this user's, no links) in `~/Library/Application Support/Signalbox`,
in the shapes the pinned claude-config scripts read (`scripts/PreparedArtifacts/UNIT-EXECUTION.md`, "Authority"):

| File | Read by | Holds |
|---|---|---|
| `worker-enrollment.json` | `simulator-lease.py worker-service` | hardware UUID, execution UID, `worker-one-simulator-v1` |
| `worker-admission.json` | `worker-unit-process.py` | `~/.claude` as the tool root, `/private/tmp/claude-simulator-lease`, `~/.claude/build-lease.conf`, the enrolment path |
| `worker-unit-execution.json` | `worker-unit-process.py` | `verifier-unit-owner-v1`, Core's installation UUID, the hardware UUID, the service executable and its SHA-256, `native-worker` |

Core's installation UUID and the hardware UUID are both named and never equated. Before writing, setup
requires `~/.claude/scripts/simulator-lease.py` and `scripts/worker-unit-executor.py` to carry the
pinned digests, and the policy file to be this user's, private and to have exactly one capacity line,
`simulator_slots=1`. **Setup never writes the policy**: the one-simulator choice is the owner's. If
it refuses `policy`, check `~/.claude/build-lease.conf` and, as that Mac's owner, add the line and make
the file private (`chmod 600`). The lease script and the unit process read that same file.

Refusals leave every file as it was: `linked` (a link in the records' path or place), `foreignUser`,
`foreignHost` (a record naming another Mac or another installation; never adopted, even by renewal),
`unrecognized` (a file in a record's place this product did not write, or one readable by others),
`policy`, `tooling`, `owner`, `renewalRequired`, `busy` and `storage`.

An update removes the execution record first and writes it last, each file whole through a private
temporary file and a rename. A setup stopped at any point leaves a service that may not execute, never
one trusted under a mix of old and new records; running `enrol` again completes it. The records persist
across service restarts and logins.

**A replaced service.** The execution record names the service binary by path and digest. Installing a
new build changes both, and the service then refuses to start the execution adapter
(`ownerChanged`), and `--service enrolment` reads `renewalRequired`. `enrol` refuses to trust it;
only `--service renew` does, after the owner has checked the build is theirs. Removing the execution
record by hand and enrolling again is the same act as renewal.

**Rollback.** Pause, let current work finish and stop the idle service. Move the three files together to
private storage outside that directory (never delete them in place without keeping a copy), then start
the service: it reads `notEnrolled`, admission answers unavailable and the adapter is not started. To
restore, move the same files back. Removing them releases no claim and revokes no controller; unpair
separately if retiring the Mac. Never publish the files or copy them to another Mac.

`--enrolment-fixture <spec.json> <status|enrol|renew>` runs the same setup against disposable places and
identities named in a file, labelled as a fixture; it never reads this Mac's records or contacts the service.

### MacBook activation (S-46)

On 2026-12-15 the paired MacBook was moved to a build of `origin/master` `d18a3f5` (S-44 and S-45) and
enrolled, in this order. The app is built on the Studio and copied; nothing is compiled on the MacBook.
What was observed is in [acceptance](ACCEPTANCE.md#paired-macbook-readiness-s-46).

1. Build on the Studio with `verify-app.sh --platform macos --build-only` into an ad-hoc arena. Compare
   `codesign -dr -` of the app and of `Contents/Library/HelperTools/SignalboxWorkerService` with the
   installed build: the designated requirements must be identical, or the Keychain access lists and the
   signed XPC check break.
2. Zip with `ditto -c -k --keepParent`, copy to `~/BuildDrive/scratch/` on the MacBook, unpack there and
   run `codesign --verify --strict --deep` on the staged app.
3. Keep a rollback copy before anything stops: `ditto` the installed app and `defaults export` both
   `com.signalbox.worker` and `com.signalbox.worker.service` into a new dated folder under
   `~/BuildDrive/evidence/` on the MacBook.
4. In one command, so the Worker is offline for seconds: `--service stop`, move the installed app into
   that folder, `ditto` the staged app into its place, verify it, `--service install`, `--service probe`.
   The pairing survives: the pin is in the login Keychain and the address in the service's preferences.
5. As the MacBook's owner, create `~/.claude/build-lease.conf` holding exactly `simulator_slots=1`, mode
   `0600` (it is ignored by that checkout's git). Then `--service enrol`, and `--service enrolment` must
   read `enrolled`.

The same evening (18:32 UTC) the MacBook was moved the same way to a build of the B-15 fix
(`fix/b15-report-clock` `6e84a9c`, landed as `a36b5de`, readiness published while an observation is out), with a new rollback
folder `~/BuildDrive/evidence/signalbox-s46-close2-preinstall-20261215/`. The replaced service binary made
`--service enrolment` read `renewalRequired`, as S-44 intends; `--service renew` answered `renewed`, and
the execution record names the new service. No re-pair and no new enrolment were needed.

**Rollback.** Stop the service, move the kept app back to `~/Applications/Signalbox Worker
Development.app`, `--service install`, then move the three owner records aside as above. The kept build
predates S-44 and does not read them.

## Service storage

At launch the helper resolves this user’s `~/BuildDrive` once. The existing root
must be owned by the user and closed to writes by others. The service creates
private directories beneath it, with an extended attribute identifying the role
of each directory. The shared `evidence` parent receives no attribute.

| Relative directory | Purpose |
|---|---|
| `SignalboxWorker/cache` | Artifact cache. The cache owner retains its own lock and pins. |
| `evidence/SignalboxWorker` | Retained results and logs |
| `SignalboxWorker/journal` | Private recovery state across launches |
| `DerivedData/adhoc/signalbox-worker` | Private working folder for attempts |

The verifier's execution
adapter accepts only a canonical, private folder strictly beneath
`~/BuildDrive/DerivedData/adhoc/` on the resolved drive’s volume, and refuses any
other as `roots` before a test starts (B-22). The helper therefore uses
`~/BuildDrive/DerivedData/adhoc/signalbox-worker`, created `0700` with the `arena`
role attribute. Each level is reached without following a link and must be this
user's and on that volume; a missing level is made, an existing one is never
changed. Until B-22 it was `SignalboxWorker/arena` under BuildDrive, which the adapter
refused on every order; that folder is no longer used and is left as it is.

The signed local client’s `--service probe` session reports only the cache, working folder and evidence
locations under `storage`. An omitted path means unavailable. The client cannot
choose the root. Missing BuildDrive, linked children, foreign directories and
unsupported ownership attributes leave affected locations unavailable. There is
no fallback or cleanup. Restore the intended storage and restart the idle helper
to resolve it again. This snapshot neither starts an executor nor opens a journal.
