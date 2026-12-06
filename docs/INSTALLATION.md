# Developer per-user installation

The menu and its signed background service are separate processes. Quitting the menu closes its local connection; the service retains its session. A second menu connects to that same service. No pairing or execution is enabled by installation.

## Identity and build

The established local development team is `9372WR2F3F`. The app identifier is `com.signalbox.worker`; its bundled command-line helper is `com.signalbox.worker.service`. Both use Apple Development signing and hardened runtime. Core remains pinned to `4b9d449e6f9de4c06caa5d7ac65bbccff2aa322d`. This is developer installation, without notarization, release or upload.

From an owned worktree, build and test with:

```sh
./test/run.sh --arena "$HOME/DerivedData/adhoc/signalbox-worker-s02"
```

The app embeds `Contents/Library/HelperTools/SignalboxWorkerService` and `Contents/Library/LaunchAgents/com.signalbox.worker.service.plist`. The LaunchAgent uses a bundle-relative executable, one per-user Mach service and an Aqua login session. It has no root privileges, pre-login execution or user-independent daemon. No plist is manually installed into a LaunchAgents directory.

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

Registration uses `SMAppService.agent(plistName:)` from the signed app. If macOS requires approval, the command returns exit 2 with a concrete setup state. The user must approve this exact developer app in System Settings → General → Login Items & Extensions before retrying `--service probe`. Do not bypass or automate protected approval. A never-registered service may report either missing or configuration unavailable; both states offer Install service in the menu. Registration errors remain explicit.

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

`--service stop` and Stop idle service ask the supervisor to atomically refuse new work and acknowledge an idle stop. Only after that acknowledgement does the app unregister this per-user service through SMAppService. The helper's own exit affects no other process. Active work refuses this operation; admission draining and stop-current-work are S-10, not implemented here. If the connection or unregister fails, the app reports failure and never claims the service stopped.

```sh
LLVM_PROFILE_FILE=/dev/null "$app" --service stop
launchctl print "gui/$(id -u)/com.signalbox.worker.service"
```

After successful idle stop the second command should report no such service; verify the previously recorded helper PID is gone. No PID search, pattern kill or global launchd changes are required. Explicit Install service is needed to enable it again.

Logout and reboot end this per-login process; an approved registration permits a fresh service session on the next login. UI closure does not simulate either event. Revoking background permission must show Service approval required and prevent contact, without fabricating Ready. Actual permission revocation, logout/restart, signed MacBook installation, paired two-host operation and Greg's visual first look remain separate pending acceptance. This local construction does not claim any of them.

The source and test evidence is recorded in the S-02 receipt under the shared run directory. Do not delete or replace the retained developer app or build arena while another session is using it.

API authority: [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice), [peer signature enforcement](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement(_:)), and [listener signature enforcement](https://developer.apple.com/documentation/foundation/nsxpclistener/setconnectioncodesigningrequirement(_:)).
