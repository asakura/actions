#!/usr/bin/env bash
# Run one gate of bump-sentinel.yml; when it fails, write the veto report.
#
# Usage: bump-sentinel-gate.sh GATE SCRIPT
#   GATE    name of the gate, as the report shows it.
#   SCRIPT  path of the gate script, which takes no arguments.
# Runner: RUNNER_TEMP.
#
# The script's output is passed through unchanged, so the runner still turns
# its "::error" lines into annotations. When it exits non-zero, each of those
# lines becomes one reason in the form a person reads ("file: message"), and
# bump-sentinel-veto.sh writes the report. The exit code is the script's.
set -euo pipefail

usage="usage: $0 GATE SCRIPT"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
gate=${1:?${usage}}
script=${2:?${usage}}
here=$(dirname "$0")

log=$(mktemp)
reasons=$(mktemp)
trap 'rm -f "${log}" "${reasons}"' EXIT

status=0
"${script}" 2>&1 | tee "${log}" || status=$?
if ((status == 0)); then
    exit 0
fi

sed -nE 's/^::error file=([^:]*)::(.*)$/\1: \2/p; s/^::error::(.*)$/\1/p' "${log}" >"${reasons}"
# A script that stops on a failed command (a gh call, for one) prints no
# "::error" line.
if [[ ! -s ${reasons} ]]; then
    echo "the gate failed without a reason; the job log has its output" >"${reasons}"
fi
"${here}/bump-sentinel-veto.sh" "${gate}" "${reasons}"
exit "${status}"
