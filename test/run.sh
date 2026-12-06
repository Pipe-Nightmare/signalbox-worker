#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
exec "$HOME/.claude/scripts/verify-app.sh" --repo "$repo" --platform macos "$@"
