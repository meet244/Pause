#!/bin/bash
# Runs the unit tests and prints failures plus the XCTest summary line.
cd "$(dirname "$0")/.." && set -o pipefail
out=$(swift test 2>&1 | sed $'s/\x1b\\[[0-9;]*m//g'); code=$?
[ $code -eq 0 ] && echo "$out" | grep -q "with [1-9][0-9]* failures" && code=1
echo "$out" | grep -E "error: |failed \(" | grep -v "Command line" | sed 's#.*/Tests/#Tests/#; s#.*/Sources/#Sources/#' | awk '!seen[$0]++' | head -25
echo "$out" | grep -E "Executed [0-9]+ tests?" | tail -1
exit $code
