#!/usr/bin/env bash
# Run with bash test/budget-test.sh. No Xcode or maintainer tools required.
set -euo pipefail
cd "$(dirname "$0")"

check() {
  local expected=$1 last=$2 result=0 output
  output=$(LC_ALL=C awk -f budget.awk) || result=$?
  if [[ $result != "$expected" || "${output##*$'\n'}" != "$last" ]]; then
    printf 'Expected exit %s and %s, got %s and %s\n' "$expected" "$last" "$result" "$output" >&2
    exit 1
  fi
}

# The hosted overrun and its empty XCTest wrapper.
check 1 'Worker test budget used 312s of 300s' <<'LOG'
Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds
Test run with 245 tests in 20 suites passed after 311.003 seconds.
LOG
# Repeated totals count once per framework. Round only after combining them.
check 0 'Worker test budget used 300s of 300s' <<'LOG'
Executed 1 test, with 0 failures (0 unexpected) in 0.100 (0.125) seconds
Executed 2 tests, with 0 failures (0 unexpected) in 0.200 (0.250) seconds
Test run with 1 test in 1 suite passed after 299.750 seconds.
LOG
check 1 'Worker test budget used 301s of 300s' <<'LOG'
Test run with 1 test in 1 suite passed after 300.001 seconds.
LOG
check 2 'Worker test budget unavailable. No nonempty test summary.' </dev/null
check 2 'Worker test budget unavailable. No nonempty test summary.' <<'LOG'
Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds
LOG
