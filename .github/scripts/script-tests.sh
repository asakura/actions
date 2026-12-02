#!/usr/bin/env bash
# Run every test in .github/scripts/tests, also after one failed, so the
# output shows every failing check.
#
# Usage: script-tests.sh
# Run from the repository root. Prints each test file's name, then its
# output.
# Exits 1 when any test failed.
set -euo pipefail

status=0
for test in .github/scripts/tests/*.sh; do
    echo "${test}:"
    "${test}" 2>&1 || status=1
done
exit "${status}"
