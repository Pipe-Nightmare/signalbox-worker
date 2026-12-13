#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
verify="$HOME/.claude/scripts/verify-app.sh"

# The maintainer's machines run the full gate through a private script that queues
# builds and drives the shared Macs. Anywhere else (contributors, GitHub Actions) this
# runs the scheme's tests directly with ad-hoc signing, which needs no Apple team.
# Extra arguments go to verify-app.sh there and to xcodebuild here.
if [ -x "$verify" ]; then
  exec "$verify" --repo "$repo" --platform macos "$@"
fi

# Three tests drive the real signed XPC route, whose peer check requires the app and
# service to carry the maintainer's Developer ID team signature (9372WR2F3F). An ad-hoc
# build cannot satisfy it, so they are skipped here and only here: the maintainer's
# gate above still runs them.
skip_signed=(
  "-skip-testing:SignalboxWorkerTests/PairingTests/actualAuthenticatedXPCForwardsFixturePairingAndExplicitApproval()"
  "-skip-testing:SignalboxWorkerTests/ServiceLifecycleTests/genuineAuthenticatedXPCSharesSupervisorAcrossReconnections()"
  "-skip-testing:SignalboxWorkerTests/LinkIdentityTests/theActionCrossesTheSignedXPCRouteAndIsRefusedFromAnyOtherClient()"
)

# pipefail preserves build and test failures even when the budget passes.
xcodebuild test \
  -project "$repo/SignalboxWorker.xcodeproj" \
  -scheme SignalboxWorker \
  -destination 'platform=macOS' \
  -derivedDataPath "${SIGNALBOX_BUILD_PATH:-$repo/build/dd}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  "${skip_signed[@]}" \
  "$@" 2>&1 | LC_ALL=C awk -f "$repo/test/budget.awk"
