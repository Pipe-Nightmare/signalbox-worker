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

exec xcodebuild test \
  -project "$repo/SignalboxWorker.xcodeproj" \
  -scheme SignalboxWorker \
  -destination 'platform=macOS' \
  -derivedDataPath "${SIGNALBOX_BUILD_PATH:-$repo/build/dd}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  "$@"
