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

# Every test runs here too, including the three that drive the real XPC route: an ad-hoc test
# host has no team signature, so under ADHOC_ROUTE_TESTS those tests check its identifier in
# place of the production requirement. The production requirement keeps its own test, which
# accepts the host only on the maintainer's team-signed gate above (H-02).
# pipefail preserves build and test failures even when the budget passes.
xcodebuild test \
  -project "$repo/SignalboxWorker.xcodeproj" \
  -scheme SignalboxWorker \
  -destination 'platform=macOS' \
  -derivedDataPath "${SIGNALBOX_BUILD_PATH:-$repo/build/dd}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= 'OTHER_SWIFT_FLAGS=$(inherited) -D ADHOC_ROUTE_TESTS' \
  "$@" 2>&1 | LC_ALL=C awk -f "$repo/test/budget.awk"
