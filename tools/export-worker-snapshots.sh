#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
[[ $# -eq 1 && "$1" == /* ]] || { echo 'Use an absolute new evidence directory' >&2; exit 2; }
out="$1"
[[ ! -e "$out" ]] || { echo 'Export directory already exists' >&2; exit 2; }
mkdir -p "$out"
"$repo/test/run.sh" --arena "${SIGNALBOX_WORKER_ARENA:-$HOME/DerivedData/adhoc/signalbox-worker-s01}" --build-only
for fixture in active idle unknown long-title; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --fixture "$fixture" --appearance "$appearance" --capture "$out/$fixture-$appearance.png" --state "$out/$fixture-$appearance.json"
  done
done

for fixture in competing unknown cancelled; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --admission-fixture "$fixture" --appearance "$appearance" --capture "$out/admission-$fixture-$appearance.png" --state "$out/admission-$fixture-$appearance.json"
  done
done

# Each artifact fixture makes and removes its own cache beneath this existing owned scratch directory.
scratch="${SIGNALBOX_WORKER_SCRATCH:-$HOME/BuildDrive/scratch}"
mkdir -p "$scratch"
for fixture in admitted receiving corrupt escape toolchain; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --artifact-fixture "$fixture" --artifact-scratch "$scratch" --appearance "$appearance" --capture "$out/artifact-$fixture-$appearance.png" --state "$out/artifact-$fixture-$appearance.json"
  done
done

# Each execution fixture replays a recorded invocation beneath the same scratch directory. It runs no Xcode.
for fixture in passed failed inconclusive held refused; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --execution-fixture "$fixture" --execution-scratch "$scratch" --appearance "$appearance" --capture "$out/execution-$fixture-$appearance.png" --state "$out/execution-$fixture-$appearance.json"
  done
done

# Each receipt fixture collects that replay's evidence and sends it to a stand-in. It contacts no Studio.
for fixture in delivered failed zero-tests interrupted repeated; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --receipt-fixture "$fixture" --receipt-scratch "$scratch" --appearance "$appearance" --capture "$out/receipt-$fixture-$appearance.png" --state "$out/receipt-$fixture-$appearance.json"
  done
done

# Each recovery fixture replays one way an attempt loses its authority. It stops no process and contacts no Studio.
for fixture in disconnect late-success restart restart-running quarantined; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --recovery-fixture "$fixture" --recovery-scratch "$scratch" --appearance "$appearance" --capture "$out/recovery-$fixture-$appearance.png" --state "$out/recovery-$fixture-$appearance.json"
  done
done

# Each drain fixture replays what someone at this Mac may ask. It stops no service, process or simulator.
for fixture in pause drain stop-current stop-held restart; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --drain-fixture "$fixture" --drain-scratch "$scratch" --appearance "$appearance" --capture "$out/drain-$fixture-$appearance.png" --state "$out/drain-$fixture-$appearance.json"
  done
done

for fixture in capabilities power-loss missing-runtime stale unavailable lease-unknown; do
  for appearance in light dark; do
    "$repo/tools/run-worker.sh" --built --readiness-fixture "$fixture" --appearance "$appearance" --capture "$out/readiness-$fixture-$appearance.png" --state "$out/readiness-$fixture-$appearance.json"
  done
done
