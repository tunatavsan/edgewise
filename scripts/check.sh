#!/usr/bin/env bash
# The gate: zero-warning build of every target and all tests. Failing tests are named, not hidden.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors 2>&1 | grep -E "error:|recorded an issue|Test run|Executed" | tail -40
