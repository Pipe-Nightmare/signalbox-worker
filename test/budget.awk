# Stream the build log, timing only the tests. Xcode can repeat XCTest totals
# at several suite levels. Add the longest wall time from each framework once.
{ print; fflush() }
/Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed) after [0-9]+([.][0-9]+)? seconds/ {
    split($0, parts, "Test run with ")
    if (parts[2] + 0 > 0) ran = 1
    sub(/^.* after /, "")
    if ($0 + 0 > swift) swift = $0 + 0
}
/Executed [0-9]+ tests?, with .* in [0-9.]+ \([0-9]+([.][0-9]+)?\) seconds/ {
    split($0, parts, "Executed ")
    if (parts[2] + 0 > 0) ran = 1
    sub(/^.*\(/, "")
    if ($0 + 0 > xctest) xctest = $0 + 0
}
END {
    if (!ran) {
        print "Worker test budget unavailable. No nonempty test summary."
        exit 2
    }
    total = swift + xctest
    seconds = int(total) + (total > int(total))
    printf "Worker test budget used %ds of 300s\n", seconds
    if (seconds > 300) exit 1
}
