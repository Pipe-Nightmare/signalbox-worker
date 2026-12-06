#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
arena="${SIGNALBOX_WORKER_ARENA:-$HOME/DerivedData/adhoc/signalbox-worker-s01}"
if [[ "${1:-}" == --built ]]; then shift
else "$repo/test/run.sh" --arena "$arena" --build-only
fi
args=(); image=""; state=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --capture|--state)
      [[ $# -ge 2 && "$2" == /* ]] || { echo 'Export needs an absolute output path' >&2; exit 2; }
      if [[ "$1" == --capture ]]; then image="$2"; args+=(--capture /dev/fd/3)
      else state="$2"; args+=(--state /dev/fd/4); fi
      shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
[[ -z "$state" || -n "$image" ]] || { echo 'State export requires capture' >&2; exit 2; }
export LLVM_PROFILE_FILE=/dev/null
if [[ -n "$image" ]]; then
  [[ ! -e "$image" && ( -z "$state" || ! -e "$state" ) ]] || { echo 'Export refuses to overwrite existing output' >&2; exit 2; }
  # No pointer-driving UI: native render uses the same SwiftUI menu composition.
  "$arena/Build/Products/Debug/Signalbox Worker.app/Contents/MacOS/Signalbox Worker" "${args[@]}" 3> "$image" 4> "${state:-/dev/null}"
else
  exec "$arena/Build/Products/Debug/Signalbox Worker.app/Contents/MacOS/Signalbox Worker" "${args[@]}"
fi
