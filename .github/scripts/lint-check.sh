#!/usr/bin/env bash
# Run one lint check: print its output, save it for lint-report.sh and, for
# gcc-style output, add a GitHub annotation per finding.
#
# Usage: lint-check.sh <command> [<argument>...]
# Env:
#   CHECK_OUTPUT    file the command's stdout and stderr are saved to; its
#                   directory is created.
#   CHECK_ANNOTATE  "gcc" to pass the output through annotate-gcc.sh, "none"
#                   for output with no line format to annotate.
# Exits with the command's status, or with tee's or annotate-gcc.sh's when
# one of them fails.
set -euo pipefail

output=${CHECK_OUTPUT:?CHECK_OUTPUT is required}
annotate=${CHECK_ANNOTATE:?CHECK_ANNOTATE is required}
if (($# == 0)); then
    echo "lint-check.sh: no command given" >&2
    exit 2
fi
mkdir -p "$(dirname "${output}")"

case "${annotate}" in
    gcc) "$@" 2>&1 | tee "${output}" | "$(dirname "$0")/annotate-gcc.sh" ;;
    none) "$@" 2>&1 | tee "${output}" ;;
    *)
        echo "lint-check.sh: CHECK_ANNOTATE must be gcc or none, got ${annotate}" >&2
        exit 2
        ;;
esac
